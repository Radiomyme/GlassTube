import Foundation

// MARK: - Depth-first searches over InnerTube JSON

/// Shared depth-first searches over the `[String: Any]` / `[Any]` trees `JSONSerialization`
/// gives for InnerTube responses, in place of the hand-written recursive walkers each parser had.
///
/// Traversal is pre-order and depth-first. Array elements are visited in index order; a
/// dictionary's values in the dictionary's own iteration order (`dict.values`), as the old
/// walkers did. A Swift dictionary has no document order, so "first" means first in that order:
/// only rely on it when at most one node matches, or when any match will do.
///
/// Depth: the root is at depth 0, and each step into a dictionary value or an array element
/// adds 1. A node at `depth >= maxDepth` is neither visited nor descended into (so
/// `maxDepth: 1` visits the root alone). Scalars are never visited; they only count as nodes
/// for `onDepthLimit`.
enum JSONSearch {

    /// The default depth limit: the deepest any parser used before these helpers (60, the like
    /// count). Call sites pass their own limit when they used a smaller one.
    static let defaultMaxDepth = 60

    /// What `walk` does after visiting a dictionary.
    enum Step {
        /// Visit the dictionary's values.
        case descend
        /// Don't visit this dictionary's values; carry on with its siblings.
        case skipChildren
        /// End the whole walk.
        case stop
    }

    /// Visits every dictionary under `root`, `root` included, depth-first.
    ///
    /// - Parameters:
    ///   - onDepthLimit: called once for each node skipped because it is at `maxDepth`.
    ///   - visit: decides, for each dictionary, whether to go into its values.
    /// - Returns: `true` when `visit` stopped the walk.
    @discardableResult
    static func walk(
        _ root: Any,
        maxDepth: Int = defaultMaxDepth,
        onDepthLimit: (() -> Void)? = nil,
        _ visit: ([String: Any]) -> Step
    ) -> Bool {
        walk(root, depth: 0, maxDepth: maxDepth, onDepthLimit: onDepthLimit, visit)
    }

    private static func walk(
        _ node: Any,
        depth: Int,
        maxDepth: Int,
        onDepthLimit: (() -> Void)?,
        _ visit: ([String: Any]) -> Step
    ) -> Bool {
        guard depth < maxDepth else {
            onDepthLimit?()
            return false
        }
        if let dict = node as? [String: Any] {
            switch visit(dict) {
            case .stop: return true
            case .skipChildren: return false
            case .descend:
                for value in dict.values
                where walk(value, depth: depth + 1, maxDepth: maxDepth, onDepthLimit: onDepthLimit, visit) {
                    return true
                }
            }
        } else if let array = node as? [Any] {
            for item in array
            where walk(item, depth: depth + 1, maxDepth: maxDepth, onDepthLimit: onDepthLimit, visit) {
                return true
            }
        }
        return false
    }

    /// The first non-`nil` result of `match` over the dictionaries under `root`. A dictionary
    /// `match` returns `nil` for is descended into.
    static func first<T>(
        in root: Any, maxDepth: Int = defaultMaxDepth, where match: ([String: Any]) -> T?
    ) -> T? {
        var found: T?
        walk(root, maxDepth: maxDepth) { dict in
            if let value = match(dict) {
                found = value
                return .stop
            }
            return .descend
        }
        return found
    }

    /// The first dictionary stored under `key` anywhere under `root`.
    static func firstDictionary(forKey key: String, in root: Any, maxDepth: Int = defaultMaxDepth) -> [String: Any]? {
        first(in: root, maxDepth: maxDepth) { $0[key] as? [String: Any] }
    }

    /// Every dictionary stored under `key` under `root`, in traversal order. A match is not
    /// searched for further matches (a `key` nested inside another `key` is not returned).
    static func allDictionaries(
        forKey key: String, in root: Any, maxDepth: Int = defaultMaxDepth
    ) -> [[String: Any]] {
        var found: [[String: Any]] = []
        walk(root, maxDepth: maxDepth) { dict in
            guard let match = dict[key] as? [String: Any] else { return .descend }
            found.append(match)
            return .skipChildren
        }
        return found
    }

    /// The value at `path` under `root`: a `String` component reads a dictionary key, an `Int`
    /// one an array index (out-of-range gives `nil`). An empty path gives `root`.
    static func value(in root: Any, at path: [any JSONPathComponent]) -> Any? {
        var current: Any? = root
        for component in path {
            guard let node = current else { return nil }
            current = component.step(into: node)
        }
        return current
    }
}

/// One step of a `JSONSearch.value(in:at:)` path: a `String` key or an `Int` index.
protocol JSONPathComponent: Sendable {
    func step(into node: Any) -> Any?
}

extension String: JSONPathComponent {
    func step(into node: Any) -> Any? { (node as? [String: Any])?[self] }
}

extension Int: JSONPathComponent {
    func step(into node: Any) -> Any? {
        guard let array = node as? [Any], array.indices.contains(self) else { return nil }
        return array[self]
    }
}

extension Dictionary where Key == String, Value == Any {
    /// The value at a key/index path, e.g. `json[path: "contents", "items", 0]`; see
    /// `JSONSearch.value(in:at:)`.
    subscript(path components: any JSONPathComponent...) -> Any? {
        JSONSearch.value(in: self, at: components)
    }
}
