import Foundation

#if os(iOS) && canImport(FoundationModels)
import FoundationModels
import SmartTubeCore
import os
#endif

// MARK: - PromptID
//
// The model copies a short id ("1", "2", ...) back with each answer, but may dress it up
// ("Row 1", "#1", " 1"). Its digits alone are read. Outside the iPhone-only block so tests on the
// tvOS Simulator cover it.

enum PromptID {
    /// The zero-based index for the model's `id`, or nil when it names no item of `count`.
    static func index(_ id: String, count: Int) -> Int? {
        guard let number = Int(String(id.filter { $0.isASCII && $0.isNumber })), number >= 1, number <= count
        else { return nil }
        return number - 1
    }
}

#if os(iOS) && canImport(FoundationModels)
// MARK: - FoundationModelsTasteIntelligence
//
// Apple Intelligence's on-device model (`SystemLanguageModel`) behind `TasteIntelligence`: it
// classifies channels into genres and writes the Recap text and the "Because you watch" lines.
// Everything runs on this iPhone: never `PrivateCloudComputeLanguageModel`, nothing is sent.
// Only the iOS 26.0 API: no `LanguageModelError`, `contextOptions:`, `metadata:` or
// `init(model: some LanguageModel)` (iOS 27), and errors are caught generically
// (`LanguageModelSession.GenerationError` is deprecated in iOS 27).
// `canImport(FoundationModels)` is true on tvOS too, where `SystemLanguageModel` is unavailable:
// hence `os(iOS)`. Core's `FallbackTasteIntelligence` checks every answer before it is shown.
//
// The model gets short ids ("1", "2", ...) instead of channel keys and row ids: it copies a
// short number back more reliably than a 24-character channel ID.

private let intelligenceLog = Logger(subsystem: appSubsystem, category: "Intelligence")

@Generable
struct GenreTagList {
    @Guide(description: "One entry per channel id given", .maximumCount(15))
    var items: [GenreTag]
}

@Generable
struct GenreTag {
    @Guide(description: "The channel's id: the number at the start of its line")
    var id: String
    // The macro passes the expression through to the schema; `GenreRawValuesTests` checks that
    // `GenreLiterals.all` equals `Genre.allCases`.
    @Guide(description: "The channel's main genre", .anyOf(GenreLiterals.all))
    var genre: String
}

@Generable
struct RecapDraft {
    @Guide(description: "A short, warm title, at most 8 words")
    var headline: String
    @Guide(description: "A playful 2 to 4 word nickname for the viewer")
    var persona: String
    @Guide(description: "Two sentences, at most 280 characters, using only the facts")
    var summary: String
}

@Generable
struct BecauseLineList {
    var items: [BecauseLine]
}

@Generable
struct BecauseLine {
    @Guide(description: "The row's id: the number at the start of the row")
    var id: String
    @Guide(description: "At most 70 characters, why these videos fit")
    var text: String
}

actor FoundationModelsTasteIntelligence: TasteIntelligence {
    /// Channels per classification request.
    static let channelBatchSize = 15
    /// "Because you watch" rows per request.
    static let becauseBatchSize = 2
    /// The longest channel or video title put in a prompt: the model's context is about 4,096
    /// tokens, and a prompt here stays under about 1,500.
    static let promptTitleLength = 60

    private static let genreInstructions = """
        Classify each YouTube channel into exactly one genre from the list. Each line is: id | channel | \
        recent video titles. Answer for every id, copying the id exactly.
        """

    // MARK: Genres

    func classifyChannels(_ items: [ChannelSample]) async -> [String: Genre] {
        var genres: [String: Genre] = [:]
        var start = 0
        while start < items.count {
            let batch = Array(items[start..<min(start + Self.channelBatchSize, items.count)])
            start += Self.channelBatchSize
            guard let answer = await classify(batch) else { break }
            genres.merge(answer) { _, new in new }
        }
        return genres
    }

    /// One request for up to 15 channels; nil when the model can't answer (no further batches).
    private func classify(_ batch: [ChannelSample]) async -> [String: Genre]? {
        let model = SystemLanguageModel(useCase: .contentTagging)
        guard Self.isReady(model, locale: .appLanguage, task: "genres") else { return nil }
        let prompt = batch.enumerated().map { index, sample in
            let titles = sample.recentTitles.map(Self.promptSafe).joined(separator: "; ")
            return "\(index + 1) | \(Self.promptSafe(sample.title)) | \(titles)"
        }
        .joined(separator: "\n")
        let session = LanguageModelSession(model: model, instructions: Self.genreInstructions)
        do {
            let response = try await session.respond(
                to: prompt, generating: GenreTagList.self, includeSchemaInPrompt: true,
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 400))
            var genres: [String: Genre] = [:]
            for tag in response.content.items {
                // Ids not asked for, and genres not in the list, are dropped.
                guard let index = PromptID.index(tag.id, count: batch.count), let genre = Genre(rawValue: tag.genre)
                else { continue }
                genres[batch[index].key] = genre
            }
            intelligenceLog.notice("genres: asked=\(batch.count) answered=\(genres.count)")
            return genres
        } catch {
            intelligenceLog.error("genres failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Recap

    func recapText(_ stats: RecapStats, facts: RecapFacts, locale: Locale) async -> RecapText? {
        let model = SystemLanguageModel.default
        guard Self.isReady(model, locale: locale, task: "recap") else { return nil }
        let language = Self.languageName(locale)
        let instructions = """
            You write a short, warm, playful recap of someone's video habits for the app GlassTube. \
            Use only the facts given. Never invent numbers, channels or videos. Write in \(language). \
            No hashtags, no emoji.
            """
        let session = LanguageModelSession(model: model, instructions: instructions)
        do {
            let response = try await session.respond(
                to: RecapPromptBuilder.prompt(facts: facts, languageName: language), generating: RecapDraft.self,
                includeSchemaInPrompt: true,
                options: GenerationOptions(temperature: 0.7, maximumResponseTokens: 300))
            let draft = response.content
            intelligenceLog.notice("recap written")
            return RecapText(
                headline: draft.headline, persona: draft.persona, summary: draft.summary, source: .appleIntelligence)
        } catch {
            intelligenceLog.error("recap failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Because lines

    func becauseLines(_ queries: [BecauseQuery], locale: Locale) async -> [String: String] {
        var lines: [String: String] = [:]
        var start = 0
        while start < queries.count {
            let batch = Array(queries[start..<min(start + Self.becauseBatchSize, queries.count)])
            start += Self.becauseBatchSize
            guard let answer = await write(batch, locale: locale) else { break }
            lines.merge(answer) { _, new in new }
        }
        return lines
    }

    /// One request for up to 2 rows; nil when the model can't answer (no further batches).
    private func write(_ batch: [BecauseQuery], locale: Locale) async -> [String: String]? {
        let model = SystemLanguageModel.default
        guard Self.isReady(model, locale: locale, task: "because") else { return nil }
        let language = Self.languageName(locale)
        let instructions = """
            Each row starts with its id, then the channel the viewer watches, then the row's videos. \
            For each row, write one short line (at most 70 characters) saying what these videos have in common, \
            with the row's id copied exactly. Write in \(language). No emoji.
            """
        let prompt = batch.enumerated().map { index, query in
            let titles = query.candidateTitles.map { "- " + Self.promptSafe($0) }.joined(separator: "\n")
            return "\(index + 1) | because you watch \(Self.promptSafe(query.channelTitle)):\n\(titles)"
        }
        .joined(separator: "\n\n")
        let session = LanguageModelSession(model: model, instructions: instructions)
        do {
            let response = try await session.respond(
                to: prompt, generating: BecauseLineList.self, includeSchemaInPrompt: true,
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 200))
            var lines: [String: String] = [:]
            for line in response.content.items {
                guard let index = PromptID.index(line.id, count: batch.count) else { continue }
                lines[batch[index].rowID] = line.text
            }
            intelligenceLog.notice("because: asked=\(batch.count) answered=\(lines.count)")
            return lines
        } catch {
            intelligenceLog.error("because failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Helpers

    /// The model is ready and speaks `locale`'s language. Checked before every request: Apple
    /// Intelligence can be turned off, or its model unloaded, at any time.
    private static func isReady(_ model: SystemLanguageModel, locale: Locale, task: String) -> Bool {
        switch model.availability {
        case .available:
            guard model.supportsLocale(locale) else {
                intelligenceLog.notice("\(task, privacy: .public): language not supported")
                return false
            }
            return true
        case .unavailable:
            // `UnavailableReason` isn't frozen: no exhaustive switch over it.
            intelligenceLog.notice("\(task, privacy: .public): model unavailable")
            return false
        }
    }

    /// The language's English name ("French"), for the instructions.
    static func languageName(_ locale: Locale) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: locale.language.languageCode?.identifier ?? "en")
            ?? "English"
    }

    /// A title on one line, without the prompt's separators, cut to `promptTitleLength`.
    private static func promptSafe(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "|", with: "/")
            .components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return String(flat.prefix(promptTitleLength))
    }
}
#endif
