import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech
@testable import AmapoaniFeatures

@Suite("Reading language certainty")
struct ReadingLanguageCertaintyTests {
    static let englishLines = [
        "Okay, sounds good.",
        "Meet me at the station.",
        "I’ll be there in five minutes.",
        "This is fine.",
        "Where are you now?",
        "Let me check that.",
        "See you tomorrow morning.",
        "Can you hear me?",
        "One moment please.",
        "That works for me.",
        "I’m on my way.",
        "Thanks a lot.",
        "What time is it?",
        "Please send the file.",
        "It’s raining outside.",
        "We should leave now.",
        "The train is late.",
        "Call me later.",
        "I forgot my keys.",
        "Good morning everyone.",
        "Turn left at the light.",
        "The coffee is ready.",
        "He said yes.",
        "She is not here.",
        "They arrived early.",
        "Is this seat taken?",
        "Keep the window open.",
        "I need a break.",
        "Let’s try again.",
        "The meeting moved to noon.",
        "Your order has shipped.",
        "No problem at all.",
        "Wait for the beep.",
        "This line is short.",
        "Read it out loud.",
        "The ferry leaves at six.",
        "Press the red button.",
        "We live near the park.",
        "Her office is upstairs.",
        "Everything looks correct.",
    ]

    static let spanishLines = [
        "Sí, claro.",
        "Nos vemos en la estación.",
        "Estoy aquí.",
        "¿Dónde estás?",
        "La reunión es a las tres.",
        "Todo está bien.",
        "Espérame un momento.",
        "No lo sé.",
        "¿Puedes oírme?",
        "Mañana por la mañana.",
        "Gracias por todo.",
        "El tren llega tarde.",
        "Voy en camino.",
        "¿Qué hora es?",
        "Envía el archivo, por favor.",
        "Está lloviendo fuera.",
        "Deberíamos salir ya.",
        "Llámame luego.",
        "Olvidé mis llaves.",
        "Buenos días a todos.",
        "Gira a la izquierda.",
        "El café está listo.",
        "Él dijo que sí.",
        "Ella no está aquí.",
        "Llegaron temprano.",
        "¿Está ocupado este asiento?",
        "Deja la ventana abierta.",
        "Necesito un descanso.",
        "Intentémoslo otra vez.",
        "La reunión se movió al mediodía.",
        "Tu pedido ya salió.",
        "No hay problema.",
        "Espera el tono.",
        "Esta línea es corta.",
        "Léelo en voz alta.",
        "El ferry sale a las seis.",
        "Pulsa el botón rojo.",
        "Vivimos cerca del parque.",
        "Su oficina está arriba.",
        "Todo parece correcto.",
    ]

    static let unsupportedPassages = [
        "Als Klara am Bahnhof ankam, war der Zug schon abgefahren.",
        "Das ist ein sehr schöner Tag für einen Spaziergang im Park.",
        "Als Klara am Bahnhof ankam, war der Zug schon abgefahren. Sie musste lachen, setzte sich auf ihren Koffer und wartete auf den nächsten.",
        "Bonjour tout le monde, ceci est une phrase assez longue pour être reconnue.",
        "Quand Lucie arriva à la gare, le train était déjà parti. Elle resta un moment à regarder les voies, sourit, puis alla chercher un café.",
        "Quando Lucia arrivò alla stazione, il treno era già partito.",
        "Quando Lucia arrivò alla stazione, il treno era già partito. Rimase a guardare i binari per un momento e poi andò a cercare un caffè.",
        "Quando a Lucia chegou à estação, o trem já tinha partido.",
        "Quando a Lucia chegou à estação, o trem já tinha partido. Ficou olhando os trilhos por um momento, sorriu e foi procurar um café.",
    ]

    static let readableOddities = [
        "1600 Amphitheatre Parkway, Mountain View, CA 94043",
        "Calle Mayor 12, 3º, 28013 Madrid",
        "Jalan Sudirman 52, Jakarta",
        "José Antonio Rodríguez",
        "Michael Chen",
        "1,234.56 42 3:30 PM 12%",
        "https://example.com/watch?v=1&x=2",
        "www.apple.com",
        "Köszönöm, viszontlátásra.",
        "Hvala, doviđenja.",
    ]

    @Test("Forty short English lines are all read as English")
    func shortEnglishLines() throws {
        var english = 0
        for line in Self.englishLines {
            let result = try ReadingLanguageDetector.primary(in: line)
            if result == .english { english += 1 }
        }
        #expect(english == Self.englishLines.count)
        #expect(Self.englishLines.count == 40)
    }

    @Test("Forty short Spanish lines are all read as Spanish")
    func shortSpanishLines() throws {
        var spanish = 0
        for line in Self.spanishLines {
            let result = try ReadingLanguageDetector.primary(in: line)
            if result == .spanish { spanish += 1 }
        }
        #expect(spanish == Self.spanishLines.count)
        #expect(Self.spanishLines.count == 40)
    }

    @Test("Addresses, names, numbers, URLs and foreign greetings are not refused")
    func odditiesAreNotRefused() throws {
        var refused = 0
        for text in Self.readableOddities {
            do {
                _ = try ReadingLanguageDetector.primary(in: text)
            } catch {
                refused += 1
            }
        }
        #expect(refused == 0)
    }

    @Test("Clear German, French, Italian and Portuguese text is refused with its code")
    func unsupportedPassagesAreRefused() throws {
        var refused: [String: Int] = [:]
        for text in Self.unsupportedPassages {
            do {
                _ = try ReadingLanguageDetector.primary(in: text)
                Issue.record("not refused: \(text)")
            } catch let failure as ReadingLanguageFailure {
                refused[failure.code, default: 0] += 1
            }
        }
        #expect(refused["de"] == 3)
        #expect(refused["fr"] == 2)
        #expect(refused["it"] == 2)
        #expect(refused["pt"] == 2)
    }

    @Test("An unclear unsupported guess follows the surrounding text")
    func unclearFollowsSurroundingText() throws {
        let short = "Köszönöm, viszontlátásra."
        #expect(ReadingLanguageDetector.phrase(short, previous: .spanish, primary: .english) == .spanish)
        #expect(ReadingLanguageDetector.phrase(short, previous: nil, primary: .english) == .english)
        #expect(ReadingLanguageDetector.phrase(short, previous: nil, primary: .spanish) == .spanish)
        #expect(try ReadingLanguageDetector.primary(in: short) == .english)
        let address = "Jalan Sudirman 52, Jakarta"
        #expect(try ReadingLanguageDetector.primary(in: address) == .english)
        #expect(ReadingLanguageDetector.phrase(address, previous: .spanish, primary: .english) == .spanish)
    }

    @Test("Whole texts in Japanese, Chinese and Thai are refused")
    func cjkAndThaiRefused() {
        let samples = [
            ("ja", "東京は日本の首都です。新幹線はとても速くて便利です。"),
            ("zh", "北京是中国的首都。高铁非常快而且很方便。"),
            ("th", "กรุงเทพฯ เป็นเมืองหลวงของประเทศไทย การเดินทางสะดวกมาก"),
        ]
        for (code, text) in samples {
            do {
                _ = try ReadingLanguageDetector.primary(in: text)
                Issue.record("not refused: \(code)")
            } catch let failure as ReadingLanguageFailure {
                #expect(failure.code == code)
            } catch {
                Issue.record("wrong error for \(code): \(error)")
            }
        }
    }

    @Test("A German, French or Japanese quote inside an article never stops the reading")
    func foreignQuotesInsideArticles() throws {
        let englishArticle =
            "The ferry was already pulling away when Clara reached the pier. She stood there for a moment, laughing at herself. The harbor was quiet that morning and nobody else was waiting."
        let spanishArticle =
            "Cuando Lucía llegó a la estación, el tren ya se había marchado. Se quedó mirando las vías un momento, sonrió, y fue a buscar un café para esperar el siguiente."
        let quotes = [
            "Als Klara am Bahnhof ankam, war der Zug schon abgefahren.",
            "Quand Lucie arriva à la gare, le train était déjà parti.",
            "東京は日本の首都です。",
        ]
        for (article, expected) in [
            (englishArticle, CoreSpeechLanguage.english),
            (spanishArticle, CoreSpeechLanguage.spanish),
        ] {
            let primary = try ReadingLanguageDetector.primary(in: article)
            #expect(primary == expected)
            for quote in quotes {
                for placement in 0..<3 {
                    let combined: String
                    switch placement {
                    case 0: combined = quote + " " + article
                    case 1: combined = article + " " + quote + " " + article
                    default: combined = article + " " + quote
                    }
                    let plans = ReadingPhraseSplitter.plans(combined, language: primary)
                    var previous: CoreSpeechLanguage?
                    for plan in plans {
                        guard let phrase = ReadingPhraseSplitter.materialize(plan, in: combined) else {
                            continue
                        }
                        let language = ReadingLanguageDetector.phrase(
                            phrase.text, previous: previous, primary: primary)
                        #expect(language == .english || language == .spanish)
                        previous = language
                    }
                }
            }
        }
    }
}
