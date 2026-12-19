import Foundation

@testable import GlassTubeCore

// MARK: - Playlist edits

extension MockInnerTubeAPI {
    func addToPlaylist(playlistId: String, videoId: String) throws {
        calls.append(Call(method: "addToPlaylist", args: [playlistId, videoId]))
        if let e = errorToThrow { throw e }
    }

    func removeFromPlaylist(playlistId: String, setVideoId: String) throws {
        calls.append(Call(method: "removeFromPlaylist", args: [playlistId, setVideoId]))
        if let e = errorToThrow { throw e }
    }
}
