import AmapoaniCore
import Foundation
import Testing

private func replacements(_ pairs: [(String, String)]) -> DictationReplacements {
    DictationReplacements(pairs.map { DictationReplacement(say: $0.0, write: $0.1) })
}

@Test func replacementsMatchWholeWordsOnlyIgnoringCase() {
    let subject = replacements([("cat", "dog")])
    #expect(subject.apply(to: "a cat and a CaT") == "a dog and a dog")
    #expect(subject.apply(to: "concatenate cats bobcat cat2 cat_x") == "concatenate cats bobcat cat2 cat_x")
    #expect(subject.apply(to: "the cat's toy") == "the cat's toy")
}

@Test func replacementsPreferTheLongestPhraseAndNeverChain() {
    let subject = replacements([("new", "old"), ("new york", "NYC"), ("old", "ancient")])
    #expect(subject.apply(to: "new york is new and old") == "NYC is old and ancient")
    let swapped = replacements([("a", "b"), ("b", "a")])
    #expect(swapped.apply(to: "a b a") == "b a b")
}

@Test func replacementsHandleSpanishAccentsInBothUnicodeForms() {
    let subject = replacements([("canción", "tema"), ("si", "no"), ("mañana", "hoy")])
    #expect(subject.apply(to: "mi canción de mañana") == "mi tema de hoy")
    #expect(subject.apply(to: "mi cancio\u{301}n de man\u{303}ana") == "mi tema de hoy")
    #expect(subject.apply(to: "CANCIÓN") == "Tema")
    #expect(subject.apply(to: "sí, si") == "sí, no")
    #expect(subject.apply(to: "canciónes") == "canciónes")
}

@Test func replacementsKeepPunctuationAroundTheWord() {
    let subject = replacements([("hello", "hi")])
    #expect(subject.apply(to: "(hello), \"hello\"! ¿hello? hello-world.") == "(hi), \"hi\"! ¿hi? hi-world.")
}

@Test func replacementsCapitaliseALowercaseResultOnlyAtASentenceStart() {
    let subject = replacements([("hello", "hi")])
    #expect(subject.apply(to: "Hello there. Hello again? Hello! ¿Hello?") == "Hi there. Hi again? Hi! ¿Hi?")
    #expect(subject.apply(to: "I said Hello to them") == "I said hi to them")
    #expect(subject.apply(to: "hello there") == "hi there")
    let brand = replacements([("phone", "iPhone")])
    #expect(brand.apply(to: "Phone rang") == "iPhone rang")
}

@Test func emptyAndDuplicatePairsAreDropped() {
    let subject = replacements([
        ("", "x"), ("   ", "y"), ("word", ""), ("word", "  "), ("hello", "hi"), ("HELLO", "hey"),
        ("  good   morning ", " gm "),
    ])
    #expect(subject.pairs.map(\.say) == ["hello", "good morning"])
    #expect(subject.pairs.map(\.write) == ["hi", "gm"])
    #expect(subject.apply(to: "hello word, good  morning") == "hi word, gm")
    #expect(replacements([]).apply(to: "hello") == "hello")
}

@Test func replacementsTreatRegularExpressionSignsLiterally() {
    let subject = replacements([("c++", "cpp"), ("(a|b)", "group"), ("$5.00", "five"), ("x.y", "dot")])
    #expect(subject.apply(to: "I like c++ and (a|b) for $5.00") == "I like cpp and group for five")
    #expect(subject.apply(to: "xzy x.y a b") == "xzy dot a b")
    let template = replacements([("cost", "$1 \\0")])
    #expect(template.apply(to: "the cost") == "the $1 \\0")
}

@Test func replacementsAreStoredAndReadBack() throws {
    let suite = "local.ahampo.tests.replacements.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let subject = replacements([("hello", "hi"), ("good morning", "gm")])
    subject.save(to: defaults)
    #expect(DictationReplacements.load(from: defaults) == subject)
}
