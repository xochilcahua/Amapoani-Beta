import Foundation

@MainActor
public final class AudioCapture {
    public static let timeLimitMinutesRange = 1...60
    public private(set) var maximumFrames: Int
    public private(set) var timeLimitMinutes: Int
    public private(set) var state: AudioCaptureState = .idle
    public var onStateChange: ((AudioCaptureState) -> Void)?
    public var onFramesLost: ((Int) -> Void)?
    public var onTimeLimitReached: (() -> Void)?
    private let device: any AudioInputDevice
    private let pipeline: CapturePipeline
    private var recordingID: UInt64 = 0
    private var deviceStartEpoch: UInt64 = 0
    private var startingDevice = false
    private var configurationChangePending = false

    public convenience init(
        device: any AudioInputDevice = AVAudioInputDevice(),
        timeLimitMinutes: Int = 10
    ) {
        self.init(
            device: device,
            timeLimitMinutes: timeLimitMinutes,
            ringCapacity: CapturePipeline.defaultRingCapacity)
    }

    public convenience init(
        device: any AudioInputDevice = AVAudioInputDevice(),
        maximumFrames: Int
    ) {
        self.init(
            device: device,
            maximumFrames: maximumFrames,
            ringCapacity: CapturePipeline.defaultRingCapacity)
    }

    init(
        device: any AudioInputDevice,
        timeLimitMinutes: Int = 10,
        ringCapacity: Int
    ) {
        let clamped = min(
            max(timeLimitMinutes, Self.timeLimitMinutesRange.lowerBound),
            Self.timeLimitMinutesRange.upperBound)
        self.device = device
        self.timeLimitMinutes = clamped
        self.maximumFrames = clamped * 60 * 16_000
        self.pipeline = CapturePipeline(
            maximumFrames: self.maximumFrames, ringCapacity: ringCapacity)
        startPipelineCallbacks()
    }

    init(
        device: any AudioInputDevice,
        maximumFrames: Int,
        ringCapacity: Int
    ) {
        self.device = device
        self.timeLimitMinutes = 10
        self.maximumFrames = max(0, maximumFrames)
        self.pipeline = CapturePipeline(
            maximumFrames: self.maximumFrames, ringCapacity: ringCapacity)
        startPipelineCallbacks()
    }

    private func startPipelineCallbacks() {
        pipeline.start(
            onLoss: { [weak self] count, recordingID in
                Task { @MainActor in
                    self?.framesLost(count, recordingID: recordingID)
                }
            },
            onLimitReached: { [weak self] recordingID in
                Task { @MainActor in
                    self?.timeLimitReached(recordingID: recordingID)
                }
            })
    }

    private func installDeviceConfigurationHandler() {
        deviceStartEpoch &+= 1
        let recording = recordingID
        let epoch = deviceStartEpoch
        device.onConfigurationChange = { [weak self] in
            self?.configurationChanged(recordingID: recording, epoch: epoch)
        }
    }

    isolated deinit {
        if state == .recording {
            device.stop()
        }
        pipeline.shutdown()
    }

    public var frameCount: Int {
        pipeline.frameCount
    }

    public var elapsed: TimeInterval {
        Double(frameCount) / Double(SpeechAudioGate.sampleRate)
    }

    public var level: Float {
        pipeline.level
    }

    public var droppedFrames: Int {
        pipeline.droppedFrames
    }

    public func resume() throws {
        guard state != .recording else { return }
        if state == .idle {
            recordingID &+= 1
        }
        guard let format = device.format, format.isValid else {
            setState(.inputUnavailable)
            throw AudioError.noInputDevice
        }
        switch pipeline.activate(format, recordingID: recordingID) {
        case .failure(let error):
            setState(.inputUnavailable)
            throw error
        case .success:
            break
        }
        configurationChangePending = false
        installDeviceConfigurationHandler()
        startingDevice = true
        do {
            try device.start(makeHandler())
        } catch {
            startingDevice = false
            configurationChangePending = false
            _ = pipeline.deactivate()
            setState(.inputUnavailable)
            if let audioError = error as? AudioError {
                throw audioError
            }
            throw AudioError.deviceFailure(error.localizedDescription)
        }
        startingDevice = false
        setState(.recording)
        if configurationChangePending {
            configurationChangePending = false
            configurationChanged(recordingID: recordingID, epoch: deviceStartEpoch)
        }
    }

    public func pause() {
        guard state == .recording else { return }
        configurationChangePending = false
        device.stop()
        _ = pipeline.deactivate()
        setState(.paused)
    }

    public func reset() {
        configurationChangePending = false
        if state == .recording {
            device.stop()
        }
        _ = pipeline.reset()
        setState(.idle)
    }

    public func samples(in range: Range<Int>? = nil) -> [Float] {
        pipeline.samples(in: range)
    }

    public func data(in range: Range<Int>? = nil) -> Data {
        let values = samples(in: range)
        return values.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress, buffer.count > 0 else { return Data() }
            return Data(bytes: base, count: buffer.count * MemoryLayout<Float>.stride)
        }
    }

    private func makeHandler() -> AudioInputHandler {
        { [pipeline] samples, count, _ in
            pipeline.write(samples, count: count)
        }
    }

    private func configurationChanged(recordingID: UInt64, epoch: UInt64) {
        guard recordingID == self.recordingID, epoch == deviceStartEpoch else { return }
        if startingDevice {
            configurationChangePending = true
            return
        }
        guard state == .recording else { return }
        device.stop()
        _ = pipeline.deactivate()
        guard let format = device.format, format.isValid else {
            setState(.inputUnavailable)
            return
        }
        switch pipeline.activate(format, recordingID: self.recordingID) {
        case .failure:
            setState(.inputUnavailable)
            return
        case .success:
            break
        }
        configurationChangePending = false
        installDeviceConfigurationHandler()
        startingDevice = true
        do {
            try device.start(makeHandler())
        } catch {
            startingDevice = false
            configurationChangePending = false
            _ = pipeline.deactivate()
            setState(.inputUnavailable)
            return
        }
        startingDevice = false
        if configurationChangePending {
            configurationChangePending = false
            configurationChanged(recordingID: recordingID, epoch: deviceStartEpoch)
        }
    }

    private func setState(_ newState: AudioCaptureState) {
        state = newState
        onStateChange?(newState)
    }

    private func framesLost(_ count: Int, recordingID: UInt64) {
        guard recordingID == self.recordingID else { return }
        onFramesLost?(count)
    }

    private func timeLimitReached(recordingID: UInt64) {
        guard recordingID == self.recordingID else { return }
        guard state == .recording else { return }
        device.stop()
        _ = pipeline.deactivate()
        setState(.paused)
        onTimeLimitReached?()
    }
}
