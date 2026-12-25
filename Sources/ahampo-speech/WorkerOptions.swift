import Foundation
import AmapoaniSpeech

struct FakeWorkerOptions: Sendable {
    var recordLaunch: URL?
    var delayReadyMilliseconds: UInt64 = 0
    var hangStart = false
    var failStart = false
    var crashStart = false
    var crashStartOnce: URL?
    var crashOnRequest = false
    var crashOnRequestOnce: URL?
    var hangRequest = false
    var errorOnRequest = false
    var errorOnRequestOnce: URL?
    var errorAfterFirstChunkOnce: URL?
    var ignoreCancel = false
    var ignoreSigterm = false
    var chunkCount = 1
    var samplesPerChunk = 2400
    var firstChunkDelayMilliseconds: UInt64 = 0
    var chunkDelayMilliseconds: UInt64 = 0
    var transcriptionDelayMilliseconds: UInt64 = 0
    var expectSamples: Int?
}

enum WorkerMode: Sendable {
    case reading(URL)
    case dictation(URL)
    case fakeReading(FakeWorkerOptions)
    case fakeDictation(FakeWorkerOptions)
}

struct WorkerConfiguration: Sendable {
    var mode: WorkerMode
}

enum WorkerOptionError: Error, LocalizedError {
    case invalidArguments(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message):
            return message
        }
    }
}

enum WorkerOptions {
    static func parse(_ arguments: [String]) throws -> WorkerConfiguration {
        guard let first = arguments.first else {
            throw WorkerOptionError.invalidArguments("missing worker mode")
        }
        let rest = Array(arguments.dropFirst())
        switch first {
        case "reading":
            guard rest.count == 1, !rest[0].isEmpty else {
                throw WorkerOptionError.invalidArguments("reading needs one model folder")
            }
            return WorkerConfiguration(mode: .reading(URL(fileURLWithPath: rest[0], isDirectory: true)))
        case "dictation":
            guard rest.count == 1, !rest[0].isEmpty else {
                throw WorkerOptionError.invalidArguments("dictation needs one model folder")
            }
            return WorkerConfiguration(
                mode: .dictation(URL(fileURLWithPath: rest[0], isDirectory: true)))
        case "fake-reading":
            return WorkerConfiguration(mode: .fakeReading(try fakeOptions(rest)))
        case "fake-dictation":
            return WorkerConfiguration(mode: .fakeDictation(try fakeOptions(rest)))
        default:
            throw WorkerOptionError.invalidArguments("unknown worker mode \(first)")
        }
    }

    private static func fakeOptions(_ arguments: [String]) throws -> FakeWorkerOptions {
        var options = FakeWorkerOptions()
        var index = 0
        func value(_ flag: String) throws -> String {
            index += 1
            guard index < arguments.count else {
                throw WorkerOptionError.invalidArguments("\(flag) needs a value")
            }
            return arguments[index]
        }
        func number(_ flag: String) throws -> UInt64 {
            let text = try value(flag)
            guard let parsed = UInt64(text) else {
                throw WorkerOptionError.invalidArguments("\(flag) needs a number")
            }
            return parsed
        }
        while index < arguments.count {
            let flag = arguments[index]
            switch flag {
            case "--record-launch":
                options.recordLaunch = URL(fileURLWithPath: try value(flag))
            case "--delay-ready":
                options.delayReadyMilliseconds = try number(flag)
            case "--hang-start":
                options.hangStart = true
            case "--fail-start":
                options.failStart = true
            case "--crash-start":
                options.crashStart = true
            case "--crash-start-once":
                options.crashStartOnce = URL(fileURLWithPath: try value(flag))
            case "--crash-on-request":
                options.crashOnRequest = true
            case "--crash-on-request-once":
                options.crashOnRequestOnce = URL(fileURLWithPath: try value(flag))
            case "--hang-request":
                options.hangRequest = true
            case "--error-on-request":
                options.errorOnRequest = true
            case "--error-on-request-once":
                options.errorOnRequestOnce = URL(fileURLWithPath: try value(flag))
            case "--error-after-first-chunk-once":
                options.errorAfterFirstChunkOnce = URL(fileURLWithPath: try value(flag))
            case "--ignore-cancel":
                options.ignoreCancel = true
            case "--ignore-sigterm":
                options.ignoreSigterm = true
            case "--chunk-count":
                options.chunkCount = try Int(number(flag))
            case "--samples-per-chunk":
                options.samplesPerChunk = try Int(number(flag))
            case "--first-chunk-delay-ms":
                options.firstChunkDelayMilliseconds = try number(flag)
            case "--chunk-delay-ms":
                options.chunkDelayMilliseconds = try number(flag)
            case "--transcription-delay-ms":
                options.transcriptionDelayMilliseconds = try number(flag)
            case "--expect-samples":
                options.expectSamples = try Int(number(flag))
            default:
                throw WorkerOptionError.invalidArguments("unknown fake option \(flag)")
            }
            index += 1
        }
        return options
    }
}
