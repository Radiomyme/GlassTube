import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VoteAuthGuardTests
//
// Signed out, a vote has no account to go to: the API refuses it before sending anything (the
// player keeps it on the device instead).

@Suite("Votes need a sign-in")
struct VoteAuthGuardTests {

    /// An API whose every request fails, so a request that slips past the guard is caught
    /// without reaching the network.
    private func signedOutAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RefusingURLProtocol.self]
        return InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))
    }

    @Test func likeThrowsNotAuthenticated() async {
        let error = await #expect(throws: APIError.self) { try await signedOutAPI().like(videoId: "vid") }
        #expect(isNotAuthenticated(error))
    }

    @Test func dislikeThrowsNotAuthenticated() async {
        let error = await #expect(throws: APIError.self) { try await signedOutAPI().dislike(videoId: "vid") }
        #expect(isNotAuthenticated(error))
    }

    @Test func removeLikeThrowsNotAuthenticated() async {
        let error = await #expect(throws: APIError.self) { try await signedOutAPI().removeLike(videoId: "vid") }
        #expect(isNotAuthenticated(error))
    }

    @Test func theAppsInitWithoutATokenThrowsToo() async {
        let error = await #expect(throws: APIError.self) { try await InnerTubeAPI(authToken: nil).like(videoId: "vid") }
        #expect(isNotAuthenticated(error))
    }

    private func isNotAuthenticated(_ error: APIError?) -> Bool {
        if case .notAuthenticated = error { return true }
        return false
    }
}

/// Fails every request at once with a URL error, never `notAuthenticated`.
private final class RefusingURLProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}
