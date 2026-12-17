import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - JSONSearchTests

@Suite("JSON search")
struct JSONSearchTests {

    /// `{"a": {"b": {"c": {"d": {"leaf": 1}}}}}`: `leaf`'s dictionary is at depth 4.
    private let deep: [String: Any] = ["a": ["b": ["c": ["d": ["leaf": 1]]]]]

    /// One key per level: sibling keys of a dictionary come in no set order.
    @Test("Arrays are walked in index order, depth-first (pre-order)")
    func arrayOrder() {
        let json: [String: Any] = [
            "items": [
                ["r": ["id": "1", "children": [["r": ["id": "1a"]]]]],
                ["r": ["id": "2"]],
                ["x": [["r": ["id": "3"]], ["r": ["id": "4"]]]],
            ]
        ]
        var visited: [String] = []
        JSONSearch.walk(json) { dict in
            if let id = dict["id"] as? String { visited.append(id) }
            return .descend
        }
        #expect(visited == ["1", "1a", "2", "3", "4"])
    }

    @Test("first returns the first match in traversal order and stops there")
    func firstStops() {
        let json: [String: Any] = ["list": [["k": ["n": 1]], ["k": ["n": 2]]]]
        var visits = 0
        let found = JSONSearch.first(in: json) { dict -> Int? in
            visits += 1
            return (dict["k"] as? [String: Any])?["n"] as? Int
        }
        #expect(found == 1)
        // The root, the first element: nothing after the match is visited.
        #expect(visits == 2)
    }

    @Test("first descends into a dictionary whose match is nil")
    func firstDescendsOnNil() {
        let json: [String: Any] = ["k": ["wrong": true, "inner": ["k": ["ok": "yes"]]]]
        let found = JSONSearch.first(in: json) { ($0["k"] as? [String: Any])?["ok"] as? String }
        #expect(found == "yes")
    }

    @Test("allDictionaries collects every match in order and doesn't look inside a match")
    func allInOrder() {
        let json: [String: Any] = [
            "rows": [
                ["r": ["id": "1", "nested": ["r": ["id": "inside"]]]],
                ["other": ["r": ["id": "2"]]],
                ["r": ["id": "3"]],
            ]
        ]
        let ids = JSONSearch.allDictionaries(forKey: "r", in: json).compactMap { $0["id"] as? String }
        #expect(ids == ["1", "2", "3"])
    }

    @Test("first vs all: firstDictionary is the first of allDictionaries")
    func firstVsAll() {
        let json: [String: Any] = ["a": [["r": ["id": "x"]], ["r": ["id": "y"]]]]
        let all = JSONSearch.allDictionaries(forKey: "r", in: json)
        #expect(all.count == 2)
        #expect(JSONSearch.firstDictionary(forKey: "r", in: json)?["id"] as? String == "x")
    }

    @Test("A node at maxDepth is not visited; one below it is")
    func depthLimit() {
        // The dictionary holding `d` is at depth 3, `d`'s own value (holding `leaf`) at depth 4.
        #expect(JSONSearch.firstDictionary(forKey: "d", in: deep, maxDepth: 4) != nil)
        #expect(JSONSearch.firstDictionary(forKey: "d", in: deep, maxDepth: 3) == nil)
        #expect(JSONSearch.first(in: deep, maxDepth: 5) { $0["leaf"] as? Int } == 1)
        let tooDeep = JSONSearch.first(in: deep, maxDepth: 4) { $0["leaf"] as? Int }
        #expect(tooDeep == nil)
        // maxDepth 1 visits only the root.
        let rootMatch = JSONSearch.firstDictionary(forKey: "a", in: deep, maxDepth: 1)
        #expect(rootMatch != nil)
        #expect(JSONSearch.firstDictionary(forKey: "b", in: deep, maxDepth: 1) == nil)
    }

    @Test("Array elements count as one level of depth")
    func arrayDepth() {
        let json: [String: Any] = ["list": [["k": ["v": 1]]]]
        // root (0) → list array (1) → element dict (2).
        #expect(JSONSearch.firstDictionary(forKey: "k", in: json, maxDepth: 3) != nil)
        #expect(JSONSearch.firstDictionary(forKey: "k", in: json, maxDepth: 2) == nil)
    }

    @Test("onDepthLimit is called for each pruned node")
    func depthLimitCallback() {
        var pruned = 0
        let onDepthLimit = { pruned += 1 }
        JSONSearch.walk(["a": [1, 2], "b": "x"], maxDepth: 2, onDepthLimit: onDepthLimit) { _ in .descend }
        // The array's two elements are at depth 2.
        #expect(pruned == 2)
    }

    @Test("skipChildren skips a subtree and the walk carries on")
    func skipChildren() {
        let json: [String: Any] = ["list": [["skip": true, "k": ["id": "hidden"]], ["k": ["id": "shown"]]]]
        var ids: [String] = []
        JSONSearch.walk(json) { dict in
            if dict["skip"] != nil { return .skipChildren }
            if let id = (dict["k"] as? [String: Any])?["id"] as? String { ids.append(id) }
            return .descend
        }
        #expect(ids == ["shown"])
    }

    @Test("A root array and scalar roots are handled")
    func roots() {
        let array: [Any] = [["k": ["v": 1]]]
        #expect(JSONSearch.firstDictionary(forKey: "k", in: array)?["v"] as? Int == 1)
        #expect(JSONSearch.firstDictionary(forKey: "k", in: "scalar") == nil)
        #expect(JSONSearch.allDictionaries(forKey: "k", in: 42).isEmpty)
    }

    @Test("A key holding a non-dictionary isn't a match")
    func nonDictionaryValue() {
        let json: [String: Any] = ["k": "string", "inner": ["k": ["v": 2]]]
        #expect(JSONSearch.firstDictionary(forKey: "k", in: json)?["v"] as? Int == 2)
    }

    @Test("Missing keys give nil and empty results")
    func missingKeys() {
        #expect(JSONSearch.firstDictionary(forKey: "absent", in: deep) == nil)
        #expect(JSONSearch.allDictionaries(forKey: "absent", in: deep).isEmpty)
        let absent = JSONSearch.first(in: deep) { $0["absent"] as? String }
        #expect(absent == nil)
    }

    @Test("Path accessor reads keys and indexes")
    func pathAccessor() {
        let json: [String: Any] = ["contents": ["items": [["title": "first"], ["title": "second"]]]]
        #expect(json[path: "contents", "items", 1, "title"] as? String == "second")
        #expect(JSONSearch.value(in: json, at: ["contents", "items", 0, "title"]) as? String == "first")
        #expect((JSONSearch.value(in: json, at: []) as? [String: Any])?.keys.first == "contents")
    }

    @Test("Path accessor gives nil for missing keys, bad indexes and wrong types")
    func pathAccessorMisses() {
        let json: [String: Any] = ["contents": ["items": [["title": "first"]]]]
        #expect(json[path: "nope"] == nil)
        #expect(json[path: "contents", "items", 5] == nil)
        #expect(json[path: "contents", "items", -1] == nil)
        #expect(json[path: "contents", 0] == nil)
        #expect(json[path: "contents", "items", "title"] == nil)
        #expect(json[path: "contents", "items", 0, "title", "deeper"] == nil)
    }
}
