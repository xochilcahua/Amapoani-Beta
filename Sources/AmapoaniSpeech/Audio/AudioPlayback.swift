import Foundation

@MainActor
public final class AudioPlayback {
    private struct StoredChunk {
        let samples: [Int16]
        let startFrame: Int64
        let endFrame: Int64
    }

    public var onEnd: (() -> Void)?
    public var onError: ((AudioError) -> Void)?
    public private(set) var isPlaying = false
    public private(set) var isFinishedAppending = false
    public private(set) var words: [SpeechWord] = []
    private let device: any AudioOutputDevice
    private var storedSpeed: Float = 1
    private var chunks: [StoredChunk] = []
    private var endFrame: Int64 = 0
    private var sampleRate = 0
    private var configured = false
    private var fallbackFrame: Int64 = 0
    private var unavailablePositionFrames: Int64?
    private var playIntent = false
    private var pendingSeekTime: Double?
    private var pendingResume = false
    private var nextScheduleFrame: Int64 = 0
    private var inFlight = 0
    private var generation = 0
    private var endNotified = false
    private var deviceTransitionDepth = 0
    private var configurationChangePending = false
    private var configurationEpoch: UInt64 = 0

    public init(device: any AudioOutputDevice = AVAudioOutputDevice()) {
        self.device = device
        installConfigurationHandler()
    }

    private func installConfigurationHandler() {
        let epoch = configurationEpoch
        device.onConfigurationChange = { [weak self] in
            self?.handleConfigurationChange(epoch: epoch)
        }
    }

    public var speed: Float {
        get { storedSpeed }
        set {
            let clamped: Float
            if newValue.isFinite {
                clamped = min(max(newValue, 0.5), 2)
            } else {
                clamped = 1
            }
            storedSpeed = clamped
            if configured {
                device.setSpeed(clamped)
            }
        }
    }

    public var duration: Double {
        guard sampleRate > 0 else { return 0 }
        return Double(endFrame) / Double(sampleRate)
    }

    public var position: Double {
        guard sampleRate > 0 else { return 0 }
        let frame = min(max(Int64(0), currentFrame()), endFrame)
        return Double(frame) / Double(sampleRate)
    }

    public func append(_ chunk: SpeechAudioChunk) throws {
        if isFinishedAppending { throw AudioError.playbackFinished }
        let rate = chunk.sampleRate
        guard rate >= 8_000, rate <= 96_000 else {
            throw AudioError.unsupportedSampleRate(rate)
        }
        if sampleRate == 0 {
            sampleRate = rate
        } else if rate != sampleRate {
            throw AudioError.sampleRateMismatch(expected: sampleRate, actual: rate)
        }
        guard !chunk.samples.isEmpty else { return }
        let converted = chunk.samples.map { sample -> Int16 in
            let finite = sample.isFinite ? sample : 0
            let clamped = min(max(finite, -1), 1)
            return Int16((clamped * 32_767).rounded())
        }
        let start = endFrame
        let count = Int64(converted.count)
        let end = start + count
        if !chunk.words.isEmpty {
            let timelineStart = Double(start) / Double(rate)
            let delta = timelineStart - chunk.startTime
            if abs(delta) > 1e-9 {
                words.append(contentsOf: chunk.words.map { word in
                    var adjusted = word
                    adjusted.startTime += delta
                    adjusted.endTime += delta
                    return adjusted
                })
            } else {
                words.append(contentsOf: chunk.words)
            }
        }
        chunks.append(StoredChunk(samples: converted, startFrame: start, endFrame: end))
        endFrame = end

        if let pending = pendingSeekTime {
            let covered = Double(endFrame) / Double(rate) >= pending - 1e-9
            if covered {
                pendingSeekTime = nil
                let resume = pendingResume
                pendingResume = false
                let target = frame(for: pending)
                do {
                    try resolvePendingSeek(to: target, resume: resume)
                } catch {
                    pendingSeekTime = pending
                    pendingResume = resume
                    playIntent = false
                    isPlaying = false
                    report(error)
                }
            }
            return
        }
        if playIntent {
            if !configured {
                do {
                    try configureDeviceIfNeeded()
                } catch {
                    playIntent = false
                    isPlaying = false
                    report(error)
                }
                processPendingConfigurationChange()
            }
            if configured && inFlight < 3 && nextScheduleFrame < endFrame {
                let before = inFlight
                scheduleUpToLimit()
                if inFlight > before && !device.isRunning {
                    startDeviceIfNeeded()
                }
                isPlaying = inFlight > 0 && device.isRunning
            }
        }
    }

    public func finish() {
        guard !isFinishedAppending else { return }
        isFinishedAppending = true
        if pendingSeekTime != nil {
            pendingSeekTime = nil
            pendingResume = false
            playIntent = false
            isPlaying = false
            fallbackFrame = endFrame
            nextScheduleFrame = endFrame
            inFlight = 0
            if configured {
                generation &+= 1
                device.reset(toFrame: endFrame)
            }
        }
        checkForEnd()
    }

    public func play() throws {
        if let pending = pendingSeekTime {
            pendingResume = true
            let covered = sampleRate > 0 && Double(endFrame) / Double(sampleRate) >= pending - 1e-9
            if covered {
                do {
                    try resolvePendingSeek(to: frame(for: pending), resume: true)
                    pendingSeekTime = nil
                    pendingResume = false
                } catch {
                    pendingResume = true
                    report(error)
                    throw error
                }
            }
            return
        }
        guard sampleRate > 0, endFrame > 0 else {
            playIntent = true
            return
        }
        if isFinishedAppending && currentFrame() >= endFrame {
            notifyEndOnce()
            return
        }
        if playIntent && device.isRunning { return }
        let resumeBefore = currentFrame()
        do {
            try configureDeviceIfNeeded()
        } catch {
            playIntent = false
            isPlaying = false
            report(error)
            throw error
        }
        if configurationChangePending {
            processPendingConfigurationChange()
            if !configured { return }
        }
        playIntent = true
        if inFlight == 0 {
            let target = min(max(Int64(0), resumeBefore), endFrame)
            unavailablePositionFrames = nil
            fallbackFrame = target
            resetSchedule(to: target)
        }
        if inFlight > 0 {
            do {
                try transitionedDeviceCall { try device.play() }
            } catch {
                playIntent = false
                isPlaying = false
                report(error)
                throw error
            }
        }
        isPlaying = true
        processPendingConfigurationChange()
    }

    public func pause() {
        if pendingSeekTime != nil {
            pendingResume = false
            playIntent = false
            isPlaying = false
            return
        }
        guard playIntent || isPlaying else { return }
        playIntent = false
        isPlaying = false
        if configured {
            device.pause()
        }
    }

    public func seek(to time: Double, resume: Bool) throws {
        guard time.isFinite else { throw AudioError.invalidSeek(time) }
        let clampedTime = max(0, time)
        if sampleRate == 0 {
            if clampedTime > 0 {
                pendingSeekTime = clampedTime
                pendingResume = resume
                playIntent = false
                isPlaying = false
                holdAtAvailableEnd()
            } else {
                pendingSeekTime = nil
                pendingResume = false
                playIntent = false
                isPlaying = false
                fallbackFrame = 0
            }
            return
        }
        let total = Double(endFrame) / Double(sampleRate)
        if isFinishedAppending && clampedTime >= total - 1e-9 {
            pendingSeekTime = nil
            pendingResume = false
            playIntent = false
            isPlaying = false
            fallbackFrame = endFrame
            nextScheduleFrame = endFrame
            inFlight = 0
            if configured {
                generation &+= 1
                device.reset(toFrame: endFrame)
            }
            checkForEnd()
            return
        }
        if clampedTime > total + 1e-9 {
            pendingSeekTime = clampedTime
            pendingResume = resume
            playIntent = false
            isPlaying = false
            holdAtAvailableEnd()
            return
        }
        pendingSeekTime = nil
        pendingResume = false
        endNotified = false
        let target = frame(for: clampedTime)
        do {
            try configureDeviceIfNeeded()
        } catch {
            report(error)
            throw error
        }
        if configurationChangePending {
            processPendingConfigurationChange()
            if !configured { return }
        }
        playIntent = resume
        resetSchedule(to: target)
        if resume && inFlight > 0 {
            do {
                try transitionedDeviceCall { try device.play() }
            } catch {
                playIntent = false
                isPlaying = false
                report(error)
                throw error
            }
        }
        isPlaying = resume
        processPendingConfigurationChange()
    }

    public func stop() {
        generation &+= 1
        inFlight = 0
        nextScheduleFrame = 0
        chunks.removeAll()
        words.removeAll()
        endFrame = 0
        sampleRate = 0
        configured = false
        fallbackFrame = 0
        unavailablePositionFrames = nil
        playIntent = false
        pendingSeekTime = nil
        pendingResume = false
        isPlaying = false
        isFinishedAppending = false
        endNotified = false
        configurationChangePending = false
        deviceTransitionDepth = 0
        configurationEpoch &+= 1
        device.stop()
    }

    public func word(at time: Double) -> SpeechWord? {
        guard time.isFinite, !words.isEmpty else { return nil }
        var low = 0
        var high = words.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let word = words[middle]
            if time < word.startTime {
                high = middle - 1
            } else if time >= word.endTime {
                low = middle + 1
            } else {
                return word
            }
        }
        return nil
    }

    private func currentFrame() -> Int64 {
        if let unavailablePositionFrames {
            return max(0, unavailablePositionFrames)
        }
        if configured {
            return max(0, device.position)
        }
        return max(0, fallbackFrame)
    }

    private func frame(for time: Double) -> Int64 {
        guard sampleRate > 0 else { return 0 }
        let raw = (max(0, time) * Double(sampleRate)).rounded()
        return min(max(Int64(0), Int64(raw)), endFrame)
    }

    private func holdAtAvailableEnd() {
        fallbackFrame = endFrame
        if configured {
            generation &+= 1
            inFlight = 0
            nextScheduleFrame = endFrame
            device.reset(toFrame: endFrame)
        }
    }

    private func resolvePendingSeek(to target: Int64, resume: Bool) throws {
        try configureDeviceIfNeeded()
        if configurationChangePending {
            processPendingConfigurationChange()
            if !configured { return }
        }
        endNotified = false
        playIntent = resume
        resetSchedule(to: target)
        if resume && inFlight > 0 {
            do {
                try transitionedDeviceCall { try device.play() }
            } catch {
                playIntent = false
                isPlaying = false
                report(error)
                throw error
            }
        }
        isPlaying = resume
        processPendingConfigurationChange()
    }

    private func configureDeviceIfNeeded() throws {
        if configured { return }
        guard sampleRate > 0 else { return }
        configurationEpoch &+= 1
        installConfigurationHandler()
        do {
            try transitionedDeviceCall {
                try device.configure(sampleRate: sampleRate)
            }
        } catch {
            let audioError: AudioError
            if let error = error as? AudioError {
                audioError = error
            } else {
                audioError = .deviceFailure(error.localizedDescription)
            }
            throw audioError
        }
        configured = true
        device.setSpeed(storedSpeed)
    }

    private func transitionedDeviceCall(_ body: () throws -> Void) rethrows {
        deviceTransitionDepth += 1
        defer { deviceTransitionDepth -= 1 }
        try body()
    }

    private func processPendingConfigurationChange() {
        guard deviceTransitionDepth == 0, configurationChangePending else { return }
        configurationChangePending = false
        handleConfigurationChange(epoch: configurationEpoch)
    }

    private func resetSchedule(to frame: Int64) {
        let target = min(max(Int64(0), frame), endFrame)
        generation &+= 1
        inFlight = 0
        nextScheduleFrame = target
        fallbackFrame = target
        if configured {
            device.reset(toFrame: target)
        }
        scheduleUpToLimit()
    }

    private func scheduleUpToLimit() {
        guard configured, sampleRate > 0 else { return }
        while inFlight < 3, nextScheduleFrame < endFrame {
            guard let chunk = chunk(containing: nextScheduleFrame) else { break }
            let offset = Int(nextScheduleFrame - chunk.startFrame)
            let count = chunk.samples.count - offset
            guard count > 0 else { break }
            let slice = PlaybackSlice(
                samples: chunk.samples,
                offset: offset,
                count: count,
                startFrame: nextScheduleFrame,
                sampleRate: sampleRate)
            let scheduledGeneration = generation
            nextScheduleFrame += Int64(count)
            inFlight += 1
            device.schedule(slice) { [weak self] in
                self?.bufferCompleted(generation: scheduledGeneration)
            }
        }
    }

    private func chunk(containing frame: Int64) -> StoredChunk? {
        var low = 0
        var high = chunks.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let chunk = chunks[middle]
            if frame < chunk.startFrame {
                high = middle - 1
            } else if frame >= chunk.endFrame {
                low = middle + 1
            } else {
                return chunk
            }
        }
        return nil
    }

    private func bufferCompleted(generation completedGeneration: Int) {
        guard completedGeneration == generation else { return }
        if inFlight > 0 {
            inFlight -= 1
        }
        scheduleUpToLimit()
        if playIntent && inFlight > 0 && !device.isRunning {
            startDeviceIfNeeded()
        }
        checkForEnd()
    }

    private func startDeviceIfNeeded() {
        do {
            try transitionedDeviceCall { try device.play() }
        } catch {
            playIntent = false
            isPlaying = false
            report(error)
            return
        }
        processPendingConfigurationChange()
    }

    private func checkForEnd() {
        guard isFinishedAppending, endFrame > 0, !endNotified,
              inFlight == 0, nextScheduleFrame >= endFrame else { return }
        notifyEndOnce()
    }

    private func notifyEndOnce() {
        guard !endNotified else { return }
        endNotified = true
        playIntent = false
        isPlaying = false
        onEnd?()
    }

    private func handleConfigurationChange(epoch: UInt64) {
        guard epoch == configurationEpoch else { return }
        if deviceTransitionDepth > 0 {
            configurationChangePending = true
            return
        }
        guard sampleRate > 0, endFrame > 0 else { return }
        let saved = min(max(Int64(0), currentFrame()), endFrame)
        generation &+= 1
        inFlight = 0
        let resume = playIntent
        deviceTransitionDepth += 1
        var repeatChange = false
        do {
            try device.configure(sampleRate: sampleRate)
            configured = true
            device.setSpeed(storedSpeed)
            unavailablePositionFrames = nil
            if pendingSeekTime != nil {
                fallbackFrame = endFrame
                device.reset(toFrame: endFrame)
                nextScheduleFrame = endFrame
                playIntent = false
                isPlaying = false
            } else {
                playIntent = resume
                resetSchedule(to: saved)
                if resume && inFlight > 0 {
                    do {
                        try device.play()
                    } catch {
                        playIntent = false
                        isPlaying = false
                        deviceTransitionDepth -= 1
                        report(error)
                        return
                    }
                }
                isPlaying = resume && inFlight > 0
            }
            if configurationChangePending {
                configurationChangePending = false
                repeatChange = true
            }
            deviceTransitionDepth -= 1
            if repeatChange {
                handleConfigurationChange(epoch: configurationEpoch)
            }
        } catch {
            let audioError: AudioError
            if let error = error as? AudioError {
                audioError = error
            } else {
                audioError = .deviceFailure(error.localizedDescription)
            }
            configured = false
            playIntent = false
            isPlaying = false
            unavailablePositionFrames = saved
            configurationChangePending = false
            deviceTransitionDepth -= 1
            report(audioError)
        }
    }

    private func report(_ error: Error) {
        if let audioError = error as? AudioError {
            onError?(audioError)
        } else {
            onError?(.deviceFailure(error.localizedDescription))
        }
    }
}
