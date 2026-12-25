import AVFoundation
import Foundation

@MainActor
public final class AVAudioInputDevice: AudioInputDevice {
    private let engine = AVAudioEngine()
    public var onConfigurationChange: (() -> Void)?
    private var running = false
    private var tapInstalled = false
    private var starting = false
    private var configurationChangePending = false
    private var observer: NSObjectProtocol?

    public init() {}

    isolated deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public var format: AudioFormat? {
        let input = engine.inputNode
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate.isFinite, hardware.sampleRate > 0,
              hardware.channelCount > 0 else {
            return nil
        }
        return AudioFormat(
            sampleRate: hardware.sampleRate, channels: Int(hardware.channelCount))
    }

    public func start(_ handler: @escaping AudioInputHandler) throws {
        if running { return }
        installObserverIfNeeded()
        let input = engine.inputNode
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate.isFinite, hardware.sampleRate > 0,
              hardware.channelCount > 0 else {
            throw AudioError.noInputDevice
        }
        let format = AudioFormat(
            sampleRate: hardware.sampleRate, channels: Int(hardware.channelCount))
        if tapInstalled {
            input.removeTap(onBus: 0)
            tapInstalled = false
        }
        input.installTap(
            onBus: 0,
            bufferSize: 2_048,
            format: hardware,
            block: Self.tapBlock(format: format, handler: handler))
        tapInstalled = true
        engine.prepare()
        configurationChangePending = false
        starting = true
        do {
            try engine.start()
        } catch {
            starting = false
            configurationChangePending = false
            input.removeTap(onBus: 0)
            tapInstalled = false
            engine.stop()
            engine.reset()
            AudioLog.microphone.error("input failed to start, code \((error as NSError).code, privacy: .public)")
            throw AudioError.deviceFailure(error.localizedDescription)
        }
        starting = false
        running = true
        AudioLog.microphone.notice("input started")
        if configurationChangePending {
            configurationChangePending = false
            configurationChanged()
        }
    }

    public nonisolated static func tapBlock(
        format: AudioFormat,
        handler: @escaping AudioInputHandler
    ) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in
            let count = Int(buffer.frameLength)
            guard count > 0, let channel = buffer.floatChannelData?[0] else { return }
            handler(UnsafePointer(channel), count, format)
        }
    }

    public func stop() {
        configurationChangePending = false
        starting = false
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        engine.reset()
        running = false
    }

    private func installObserverIfNeeded() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name.AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.configurationChanged()
            }
        }
    }

    private func configurationChanged() {
        if starting {
            configurationChangePending = true
            return
        }
        guard running else { return }
        running = false
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        engine.reset()
        onConfigurationChange?()
    }
}

@MainActor
public final class AVAudioOutputDevice: AudioOutputDevice {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let offline: Bool
    public var onConfigurationChange: (() -> Void)?
    private var pcmFormat: AVAudioFormat?
    private var configured = false
    private var connected = false
    private var manualRenderingEnabled = false
    private var originFrame: Int64 = 0
    private var lastKnownFrame: Int64 = 0
    private var currentSpeed: Float = 1
    private var awaitingFreshRender = false
    private var staleNodeSampleTime: Int64?
    private var configuring = false
    private var configurationChangePending = false
    private var observer: NSObjectProtocol?

    public init(offline: Bool = false) {
        self.offline = offline
        engine.attach(player)
        engine.attach(timePitch)
    }

    isolated deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public var isRunning: Bool {
        engine.isRunning && player.isPlaying
    }

    public var position: Int64 {
        if awaitingFreshRender {
            if offline {
                return max(0, lastKnownFrame)
            }
            if let nodeTime = player.lastRenderTime,
               nodeTime.isSampleTimeValid || nodeTime.isHostTimeValid,
               nodeTime.sampleTime != staleNodeSampleTime {
                awaitingFreshRender = false
            } else {
                return max(0, lastKnownFrame)
            }
        }
        if player.isPlaying, let nodeTime = player.lastRenderTime,
           nodeTime.isSampleTimeValid || nodeTime.isHostTimeValid,
           let playerTime = player.playerTime(forNodeTime: nodeTime),
           playerTime.isSampleTimeValid, playerTime.sampleTime >= 0 {
            let outputRate = Double(playerTime.sampleRate)
            let sourceRate = pcmFormat?.sampleRate ?? outputRate
            let scale = outputRate > 0 ? sourceRate / outputRate : 1
            let lookahead = (1_024 + 768 * Double(currentSpeed)) * (sourceRate / 24_000)
            let audible = max(0, Double(playerTime.sampleTime) * scale - lookahead)
            let value = originFrame + Int64(audible.rounded())
            lastKnownFrame = max(lastKnownFrame, max(originFrame, value))
            return max(0, lastKnownFrame)
        }
        return max(0, lastKnownFrame)
    }

    public func configure(sampleRate: Int) throws {
        guard sampleRate >= 8_000, sampleRate <= 96_000 else {
            throw AudioError.unsupportedSampleRate(sampleRate)
        }
        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: Double(sampleRate), channels: 1) else {
            throw AudioError.deviceFailure("Could not create an output format.")
        }
        installObserverIfNeeded()
        configuring = true
        defer { configuring = false }
        player.stop()
        timePitch.reset()
        player.reset()
        if engine.isRunning {
            engine.stop()
        }
        if connected {
            engine.disconnectNodeOutput(player)
            engine.disconnectNodeOutput(timePitch)
            connected = false
        }
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        connected = true
        if offline {
            if !manualRenderingEnabled {
                do {
                    try engine.enableManualRenderingMode(
                        .offline, format: format, maximumFrameCount: 4_096)
                } catch {
                    configurationChangePending = false
                    throw AudioError.deviceFailure(error.localizedDescription)
                }
                manualRenderingEnabled = true
            } else if abs(engine.manualRenderingFormat.sampleRate - Double(sampleRate)) > 0.5 {
                configurationChangePending = false
                throw AudioError.deviceFailure("Offline rendering format cannot change.")
            }
        }
        engine.prepare()
        pcmFormat = format
        configured = true
        originFrame = 0
        lastKnownFrame = 0
        staleNodeSampleTime = player.lastRenderTime?.sampleTime
        awaitingFreshRender = true
        timePitch.rate = currentSpeed
        configuring = false
        if configurationChangePending {
            configurationChangePending = false
            configurationChanged()
        }
    }

    public func schedule(_ slice: PlaybackSlice, completion: @escaping AudioPlaybackCompletion) {
        guard let format = pcmFormat, slice.count > 0,
              let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(slice.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(slice.count)
        let start = slice.offset
        let end = min(slice.samples.count, slice.offset + slice.count)
        guard start >= 0, start < end else { return }
        let count = end - start
        slice.samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for index in 0..<count {
                channel[index] = Float(base[start + index]) / 32_767
            }
        }
        player.scheduleBuffer(
            buffer,
            completionCallbackType: .dataPlayedBack,
            completionHandler: Self.playedBlock(completion))
    }

    public nonisolated static func playedBlock(
        _ completion: @escaping AudioPlaybackCompletion
    ) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        { _ in
            Task { @MainActor in
                completion()
            }
        }
    }

    public func play() throws {
        guard configured, let _ = pcmFormat else {
            throw AudioError.deviceFailure("Output device is not configured.")
        }
        do {
            if !engine.isRunning {
                try engine.start()
            }
            player.play()
        } catch {
            throw AudioError.deviceFailure(error.localizedDescription)
        }
    }

    public func pause() {
        lastKnownFrame = position
        player.pause()
        engine.pause()
    }

    public func stop() {
        configurationChangePending = false
        configuring = false
        player.stop()
        timePitch.reset()
        player.reset()
        if engine.isRunning {
            engine.stop()
        }
        configured = false
        pcmFormat = nil
        originFrame = 0
        lastKnownFrame = 0
        awaitingFreshRender = false
        staleNodeSampleTime = nil
    }

    public func reset(toFrame frame: Int64) {
        let clamped = max(0, frame)
        player.stop()
        timePitch.reset()
        player.reset()
        originFrame = clamped
        lastKnownFrame = clamped
        staleNodeSampleTime = player.lastRenderTime?.sampleTime
        awaitingFreshRender = true
    }

    public func setSpeed(_ rate: Float) {
        let clamped = rate.isFinite ? min(max(rate, 0.5), 2) : 1
        currentSpeed = clamped
        timePitch.rate = clamped
    }

    public func renderOffline(frames: Int) throws -> [Float] {
        guard offline, manualRenderingEnabled, frames >= 0 else {
            throw AudioError.deviceFailure("Offline rendering is not configured.")
        }
        let renderFormat = engine.manualRenderingFormat
        let maximum = max(1, Int(engine.manualRenderingMaximumFrameCount))
        var output: [Float] = []
        output.reserveCapacity(frames)
        var remaining = frames
        let buffer = AVAudioPCMBuffer(
            pcmFormat: renderFormat, frameCapacity: AVAudioFrameCount(maximum))
        guard let buffer, let channel = buffer.floatChannelData?[0] else {
            throw AudioError.deviceFailure("Could not allocate the offline render buffer.")
        }
        while remaining > 0 {
            let chunk = min(remaining, maximum)
            buffer.frameLength = 0
            let status = try engine.renderOffline(AVAudioFrameCount(chunk), to: buffer)
            let rendered = Int(buffer.frameLength)
            if rendered > 0 {
                output.append(contentsOf: UnsafeBufferPointer(start: channel, count: rendered))
            }
            if rendered < chunk {
                output.append(contentsOf: [Float](repeating: 0, count: chunk - rendered))
            }
            remaining -= chunk
            if status == .insufficientDataFromInputNode || status == .error {
                if remaining > 0 {
                    output.append(contentsOf: [Float](repeating: 0, count: remaining))
                }
                break
            }
        }
        if frames > 0 {
            awaitingFreshRender = false
        }
        return output
    }

    private func installObserverIfNeeded() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name.AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.configurationChanged()
            }
        }
    }

    private func configurationChanged() {
        if configuring {
            configurationChangePending = true
            return
        }
        guard configured else { return }
        lastKnownFrame = max(originFrame, position)
        player.stop()
        timePitch.reset()
        player.reset()
        if engine.isRunning {
            engine.stop()
        }
        onConfigurationChange?()
    }
}
