import Foundation

struct PhonemeWordTiming: Sendable, Equatable {
    let startFrame: Int
    let endFrame: Int
}

enum KokoroTokenTimeline {
    static func loadVocab(from url: URL) throws -> [Unicode.Scalar: Int] {
        let data = try Data(contentsOf: url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Int] else {
            throw SpeechError.engineFailure("Invalid Kokoro vocabulary")
        }
        var map: [Unicode.Scalar: Int] = [:]
        for (key, value) in object {
            let scalars = key.unicodeScalars
            if scalars.count == 1, let scalar = scalars.first {
                map[scalar] = value
            }
        }
        return map
    }

    static func wordTimings(
        phonemes: String,
        inputIDs: [Int32],
        durations: [Int32],
        vocab: [Unicode.Scalar: Int]
    ) -> [PhonemeWordTiming] {
        guard inputIDs.count == durations.count, durations.count >= 2 else { return [] }
        guard let firstDuration = durations.first else { return [] }
        var frame = Int(firstDuration)
        var tokenIndex = 1
        let endToken = durations.count - 1
        var currentStart: Int?
        var currentEnd: Int?
        var currentHasLetter = false
        var result: [PhonemeWordTiming] = []

        func flush() {
            if let start = currentStart, let end = currentEnd, currentHasLetter, end > start {
                result.append(PhonemeWordTiming(startFrame: start, endFrame: end))
            }
            currentStart = nil
            currentEnd = nil
            currentHasLetter = false
        }

        for scalar in phonemes.unicodeScalars {
            if scalar == " " {
                flush()
                if tokenIndex < endToken, let id = vocab[scalar],
                    Int(inputIDs[tokenIndex]) == id
                {
                    frame += Int(durations[tokenIndex])
                    tokenIndex += 1
                }
                continue
            }
            guard let id = vocab[scalar] else { continue }
            guard tokenIndex < endToken else { break }
            guard Int(inputIDs[tokenIndex]) == id else {
                flush()
                continue
            }
            let duration = Int(durations[tokenIndex])
            if currentStart == nil {
                currentStart = frame
            }
            currentEnd = frame + duration
            if scalar.properties.isAlphabetic {
                currentHasLetter = true
            }
            frame += duration
            tokenIndex += 1
        }
        flush()
        return result
    }
}
