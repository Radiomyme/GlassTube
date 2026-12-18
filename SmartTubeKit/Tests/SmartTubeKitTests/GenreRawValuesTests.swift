import Testing

@testable import SmartTubeCore
@testable import SmartTubeKit

// MARK: - The on-device model's genre list
//
// `FoundationModelsTasteIntelligence` offers the model `GenreLiterals.all` (iPhone only); its
// answers are read back with `Genre(rawValue:)`. A genre added to Core must be offered too.

@Suite("GenreLiterals")
struct GenreRawValuesTests {
    @Test("the literal genre list equals Genre.allCases, in order")
    func literalsMatchGenres() {
        #expect(GenreLiterals.all == Genre.allCases.map(\.rawValue))
    }

    @Test("every genre has a symbol of its own")
    func everyGenreHasASymbol() {
        let symbols = Genre.allCases.map(AppSymbol.genre)
        #expect(Set(symbols).count == Genre.allCases.count)
        #expect(symbols.allSatisfy { !$0.isEmpty })
    }
}
