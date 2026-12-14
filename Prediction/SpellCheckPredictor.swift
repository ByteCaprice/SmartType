import AppKit

/// The action Space performs when no candidate has been explicitly selected.
enum DefaultSpaceAction: Equatable, Sendable {
    case literal
    case prediction(index: Int)
}

/// Why the Smart Space policy chose its default action.
enum DefaultSpaceReason: Equatable, Sendable {
    case protectedLiteral
    case exactCompletion
    case prefixCompletion
    case correction
    case fallbackLiteral
}

/// Raw, ordered evidence returned by the spell-checking provider.
struct SpellCheckEvidence: Equatable, Sendable {
    var completions: [String]
    var correction: String?
    var isLearnedWord: Bool
    var isIgnoredWord: Bool
}

/// Ranked alternatives and the default Space action for one composition buffer.
struct PredictionResult: Equatable, Sendable {
    var predictions: [String]
    var defaultSpaceAction: DefaultSpaceAction
    var reason: DefaultSpaceReason
}

@MainActor protocol PredictionProviding: AnyObject {
    func predictionResult(prefix: String, limit: Int) -> PredictionResult
}

/// Pure ranking policy kept separate from the live NSSpellChecker dependency.
enum SmartSpacePolicy {
    static func rank(
        prefix: String,
        evidence: SpellCheckEvidence,
        limit: Int,
        guesses: () -> [String]
    ) -> PredictionResult {
        guard !prefix.isEmpty, limit > 0 else {
            return PredictionResult(predictions: [], defaultSpaceAction: .literal, reason: .fallbackLiteral)
        }

        let lowercasedPrefix = prefix.lowercased()
        var hasExactCompletion = false
        let isProtected = evidence.isLearnedWord
            || evidence.isIgnoredWord
            || !isAutomaticCompletionToken(prefix)

        var predictions: [String] = []
        var seen = Set<String>()

        func add(_ word: String, lowercasedWord: String) {
            guard !word.isEmpty else { return }
            guard lowercasedWord != lowercasedPrefix, seen.insert(lowercasedWord).inserted else { return }
            predictions.append(word)
        }

        for completion in evidence.completions {
            // Even an exact match beyond the display limit protects literal Space.
            if predictions.count == limit, hasExactCompletion || isProtected { break }
            let candidate = completion.lowercased()
            if candidate == lowercasedPrefix {
                hasExactCompletion = true
            } else if predictions.count < limit, candidate.hasPrefix(lowercasedPrefix) {
                add(completion, lowercasedWord: candidate)
            }
        }
        let hasPrefixCompletion = !predictions.isEmpty

        if predictions.count < limit, let correction = evidence.correction {
            add(correction, lowercasedWord: correction.lowercased())
        }
        let hasAutomaticCandidate = !predictions.isEmpty
        if predictions.count < limit {
            for guess in guesses() {
                add(guess, lowercasedWord: guess.lowercased())
                if predictions.count == limit { break }
            }
        }

        if isProtected {
            return PredictionResult(
                predictions: predictions,
                defaultSpaceAction: .literal,
                reason: .protectedLiteral
            )
        }
        if hasExactCompletion {
            return PredictionResult(
                predictions: predictions,
                defaultSpaceAction: .literal,
                reason: .exactCompletion
            )
        }
        if hasAutomaticCandidate {
            return PredictionResult(
                predictions: predictions,
                defaultSpaceAction: .prediction(index: 0),
                reason: hasPrefixCompletion ? .prefixCompletion : .correction
            )
        }
        return PredictionResult(
            predictions: predictions,
            defaultSpaceAction: .literal,
            reason: .fallbackLiteral
        )
    }

    /// V1 applies automatic completion only to ordinary ASCII English words and
    /// contractions. Acronyms, identifiers, non-Latin text, and dangling apostrophes
    /// remain literal unless the user explicitly chooses a candidate.
    static func isAutomaticCompletionToken(_ token: String) -> Bool {
        var needsLetter = true
        for (index, scalar) in token.unicodeScalars.enumerated() {
            switch scalar {
            case "a" ... "z":
                needsLetter = false
            case "A" ... "Z" where index == 0:
                needsLetter = false
            case "'", "\u{2019}":
                guard !needsLetter else { return false }
                needsLetter = true
            default:
                return false
            }
        }
        return !needsLetter
    }
}

@MainActor final class SpellCheckPredictor: PredictionProviding {
    private static let language = "en_US"
    private let spellChecker = NSSpellChecker.shared
    private nonisolated let tag: Int

    init() {
        tag = NSSpellChecker.uniqueSpellDocumentTag()
    }

    deinit {
        NSSpellChecker.shared.closeSpellDocument(withTag: tag)
    }

    func predictionResult(prefix: String, limit: Int) -> PredictionResult {
        guard limit > 0, !prefix.isEmpty else {
            return PredictionResult(predictions: [], defaultSpaceAction: .literal, reason: .fallbackLiteral)
        }

        let prefixRange = NSRange(location: 0, length: (prefix as NSString).length)
        let correction = PerformanceTrace.measure("Spell correction") {
            spellChecker.correction(
                forWordRange: prefixRange,
                in: prefix,
                language: Self.language,
                inSpellDocumentWithTag: tag,
            )
        }
        let completions = PerformanceTrace.measure("Spell completions") {
            spellChecker.completions(
                forPartialWordRange: prefixRange,
                in: prefix,
                language: Self.language,
                inSpellDocumentWithTag: tag,
            ) ?? []
        }
        let isLearnedWord = spellChecker.hasLearnedWord(prefix)
        let ignoredWords = spellChecker.ignoredWords(inSpellDocumentWithTag: tag) ?? []
        let isIgnoredWord = ignoredWords.contains {
            $0.compare(prefix, options: .caseInsensitive) == .orderedSame
        }

        let evidence = SpellCheckEvidence(
            completions: completions,
            correction: correction,
            isLearnedWord: isLearnedWord,
            isIgnoredWord: isIgnoredWord
        )
        return SmartSpacePolicy.rank(prefix: prefix, evidence: evidence, limit: limit) {
            PerformanceTrace.measure("Spell guesses") {
                spellChecker.guesses(
                    forWordRange: prefixRange,
                    in: prefix,
                    language: Self.language,
                    inSpellDocumentWithTag: tag,
                ) ?? []
            }
        }
    }

    /// Compatibility accessor for callers that only need ranked alternatives.
    func completions(prefix: String, limit: Int) -> [String] {
        predictionResult(prefix: prefix, limit: limit).predictions
    }
}
