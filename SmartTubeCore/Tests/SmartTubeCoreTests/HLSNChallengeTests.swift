import Foundation
import Testing

@testable import SmartTubeCore

@Suite("HLSNChallenge")
struct HLSNChallengeTests {

    @Test func solvesTheQueryValueOfAdaptiveURLs() throws {
        let url = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=401&n=abc&rqh=1"))
        #expect(HLSNChallenge.queryValue(in: url) == "abc")
        let solved = HLSNChallenge.solvingQueryValue(in: url, with: ["abc": "xyz"])
        #expect(HLSNChallenge.queryValue(in: solved) == "xyz")
        #expect(solved.absoluteString.contains("itag=401"))
        #expect(HLSNChallenge.solvingQueryValue(in: url, with: [:]) == url)
    }

    @Test func keepsTheOtherValuesEncoded() throws {
        // A solved signature's "+" is sent as %2B: a bare "+" reads as a space on the CDN.
        let url = try #require(
            URL(string: "https://rr1.googlevideo.com/videoplayback?xpc=Eg%2BVo%3D%3D&n=abc&sig=q%2Br%3Ds%2Ft"))
        let solved = HLSNChallenge.solvingQueryValue(in: url, with: ["abc": "x+y"])
        #expect(
            solved.absoluteString
                == "https://rr1.googlevideo.com/videoplayback?xpc=Eg%2BVo%3D%3D&n=x%2By&sig=q%2Br%3Ds%2Ft")
    }
}
