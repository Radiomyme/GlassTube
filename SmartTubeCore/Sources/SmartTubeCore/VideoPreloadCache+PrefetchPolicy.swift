import Foundation
import Network

// The prefetch queue's priorities and requests, and what the network path allows it: how many
// prefetches at once and which data types.

// MARK: - PrefetchPriority

/// Priority tiers for the prefetch queue.
/// Higher raw values are dispatched first.
public enum PrefetchPriority: Int, Comparable, CaseIterable, Sendable {
    case speculative = 0  // likely next video: autoplay's next, upcoming Shorts
    case immediate = 1  // the next queue video

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

// MARK: - PrefetchRequest

struct PrefetchRequest: Sendable {
    let videoId: String
    let sponsorCategories: Set<SponsorSegment.Category>
    let authToken: String?
    let deArrowEnabled: Bool
    let priority: PrefetchPriority
    var enqueuedAt: Date
}

// MARK: - Network path policy

extension VideoPreloadCache {

    /// Maximum concurrent prefetch workers for the current network path.
    /// Returns 0 when offline — new prefetches are paused but in-flight tasks continue.
    var networkCap: Int {  // internal for tests
        guard let path = currentPath, path.status == .satisfied else {
            // No path yet or path unsatisfied — allow WiFi workers until first update.
            return currentPath == nil ? Self.maxWorkersWiFi : 0
        }
        if path.isConstrained || path.isExpensive {
            return Self.maxWorkersCellular
        }
        return Self.maxWorkersWiFi
    }

    /// Data types allowed for prefetch on the current network path.
    /// Cellular/expensive paths skip large cosmetic fetches (deArrow). End cards are never
    /// prefetched: they need a second `/player` request (Web client) per card, and are only
    /// shown at the end of a video, so the live load fetches them when the video plays.
    var allowedPrefetchDataTypes: Set<String> {  // internal for tests
        guard let path = currentPath, path.status == .satisfied else {
            return currentPath == nil
                ? ["playerInfo", "nextInfo", "sponsorSegments", "deArrowBranding"] : []
        }
        if path.isConstrained || path.isExpensive {
            return ["playerInfo", "nextInfo", "sponsorSegments"]
        }
        return ["playerInfo", "nextInfo", "sponsorSegments", "deArrowBranding"]
    }

    /// `allowedPrefetchDataTypes` without the DeArrow lookup when DeArrow is off.
    func prefetchDataTypes(deArrowEnabled: Bool) -> Set<String> {  // internal for tests
        deArrowEnabled ? allowedPrefetchDataTypes : allowedPrefetchDataTypes.subtracting(["deArrowBranding"])
    }
}
