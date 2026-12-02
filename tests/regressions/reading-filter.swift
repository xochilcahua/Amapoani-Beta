import Foundation

@main
struct ReadingFilterRegression {
    static func main() {
        func verify(_ source: String, characters: String = "", terms: String = "", expected: String) {
            let result = ReadingFilter(characters: characters, terms: terms).apply(to: source)
            precondition(result == expected, "Expected \(expected.debugDescription), got \(result.debugDescription)")
        }

        verify("  Keep  this \n\nexact. ", expected: "  Keep  this \n\nexact. ")
        verify("Keep ★ # this •", characters: "★ # •", expected: "Keep this")
        verify("Sun★rise. 🧑🏽‍💻 Done", characters: "★🧑🏽‍💻", expected: "Sun rise. Done")
        verify("Apple apples pineapple Apple_1", terms: " apple \n\n", expected: "apples pineapple Apple_1")
        verify("Newsletter: Subscribe NOW\n\nNext section.", terms: "subscribe now", expected: "Newsletter: \n\nNext section.")
        verify("Keep C++ but drop only x. [tip]", terms: "[tip]\nx", expected: "Keep C++ but drop only .")
        verify("C++ ★", characters: "+★", terms: "c++", expected: "")
        verify("Ignore ★ me and ignore AD me.", characters: "★", terms: "ignore me\nad", expected: "and .")
        verify("CAFÉ and cafe and cafe\u{0301}", terms: "café", expected: "and cafe and")
        verify("The se\u{00AD}cret is out.", terms: "secret", expected: "The is out.")
        verify("Some digits A1 1 and symbols 2", characters: "1", terms: "2", expected: "Some digits A and symbols")
        verify("click here and click\nhere", terms: "click here", expected: "and click\nhere")
        verify("like\tsubscribe", terms: "like subscribe", expected: "")

        let suite = "reading-filter-tests-\(UUID())"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        precondition(ReadingFilter.settings(in: prefs).terms.isEmpty)
        ReadingFilter.save(characters: "★", terms: "first\nsecond", in: prefs)
        let saved = ReadingFilter.settings(in: UserDefaults(suiteName: suite)!)
        precondition(saved.characters == "★" && saved.terms == "first\nsecond")
        ReadingFilter.save(characters: "", terms: "", in: prefs)
        precondition(ReadingFilter.settings(in: prefs).characters.isEmpty)
        precondition(ReadingFilter.settings(in: prefs).terms.isEmpty)
        print("Reading filter passed character, word, phrase, Unicode, whitespace and persistence checks.")
    }
}
