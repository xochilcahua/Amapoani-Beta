import AmapoaniSpeech
import Foundation

enum WorkerEntry {
    static func run() async {
        ParentWatch.start()
        let arguments = Array(CommandLine.arguments.dropFirst())
        let configuration: WorkerConfiguration
        do {
            configuration = try WorkerOptions.parse(arguments)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(2)
        }
        do {
            try await execute(configuration)
        } catch {
            let writer = SpeechWorkerPipeWriter(handle: FileHandle.standardOutput)
            writer.start()
            try? await writer.write(SpeechWorkerFrame.error(requestID: 0, error: error))
            writer.stop()
            exit(1)
        }
    }

    private static func execute(_ configuration: WorkerConfiguration) async throws {
        switch configuration.mode {
        case .reading(let directory):
            let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
            try await engine.prepare()
            try await WorkerServer.run(synthesizer: engine, fake: nil)
        case .dictation(let directory):
            let engine = ParakeetSpeechTranscriber(assetsDirectory: directory)
            try await engine.prepare()
            try await WorkerServer.run(transcriber: engine, fake: nil)
        case .fakeReading(let fake):
            try prepareFake(fake)
            if fake.delayReadyMilliseconds > 0 {
                try await Task.sleep(
                    nanoseconds: fake.delayReadyMilliseconds * 1_000_000)
            }
            let engine = FakeSpeechSynthesizer(
                chunkCount: fake.chunkCount,
                samplesPerChunk: fake.samplesPerChunk,
                firstChunkDelayNanoseconds: fake.firstChunkDelayMilliseconds * 1_000_000,
                chunkDelayNanoseconds: fake.chunkDelayMilliseconds * 1_000_000)
            try await WorkerServer.run(synthesizer: engine, fake: fake)
        case .fakeDictation(let fake):
            try prepareFake(fake)
            if fake.delayReadyMilliseconds > 0 {
                try await Task.sleep(
                    nanoseconds: fake.delayReadyMilliseconds * 1_000_000)
            }
            let engine = FakeSpeechTranscriber(
                delayNanoseconds: fake.transcriptionDelayMilliseconds * 1_000_000)
            try await WorkerServer.run(transcriber: engine, fake: fake)
        }
    }

    private static func prepareFake(_ fake: FakeWorkerOptions) throws {
        if fake.ignoreSigterm {
            signal(SIGTERM, SIG_IGN)
        }
        if let record = fake.recordLaunch {
            WorkerFiles.appendLaunch(record)
        }
        if fake.crashStart {
            exit(1)
        }
        if let marker = fake.crashStartOnce, WorkerFiles.createMarkerIfAbsent(marker) {
            exit(1)
        }
        if fake.failStart {
            throw SpeechError.engineFailure("Fake worker failed to start")
        }
        if fake.hangStart {
            while true {
                sleep(1)
            }
        }
    }
}

await WorkerEntry.run()
