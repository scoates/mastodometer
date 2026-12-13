import Foundation

public struct ReachParameters: Sendable, Equatable {
    /// 0 = no overlap, 1 = full overlap between the author's and boosters' audiences.
    public let overlap: Double
    /// Diminishing-returns multiplier applied per additional boost.
    public let decayRate: Double

    public static let `default` = ReachParameters(overlap: 0.6, decayRate: 0.95)

    public init(overlap: Double, decayRate: Double) {
        self.overlap = min(max(overlap, 0), 1)
        self.decayRate = min(max(decayRate, 0), 1)
    }
}

public struct Booster: Codable, Sendable, Equatable {
    /// Full `user@domain` handle.
    public let handle: String
    public let followersCount: Int
    /// False when the booster opted out of storage (`OptOut.storageOnly`).
    public let allowsStorage: Bool

    public init(handle: String, followersCount: Int, allowsStorage: Bool = true) {
        self.handle = handle
        self.followersCount = followersCount
        self.allowsStorage = allowsStorage
    }
}

public struct ReachEstimate: Sendable, Equatable {
    public let authorFollowers: Int
    public let naiveUpperBound: Int
    public let estimated: Int
    /// Up to 10 boosters, most followers first.
    public let topBoosters: [Booster]

    /// `boosters` must already exclude opted-out accounts, in the order the API
    /// returned them; the decay depends on that order.
    public init(authorFollowers: Int, boosters: [Booster], parameters: ReachParameters) {
        let counts = boosters.map(\.followersCount)
        self.authorFollowers = authorFollowers
        self.naiveUpperBound = authorFollowers + counts.reduce(0, +)
        self.estimated = Self.estimateReach(
            authorFollowers: authorFollowers,
            boosterFollowers: counts,
            parameters: parameters
        )
        self.topBoosters = Array(boosters.sorted { $0.followersCount > $1.followersCount }.prefix(10))
    }

    /// Port of `estimate_reach` from mastodometer.py.
    static func estimateReach(authorFollowers: Int, boosterFollowers: [Int], parameters: ReachParameters) -> Int {
        var reach = Double(authorFollowers)
        var decay = 1.0
        for followers in boosterFollowers {
            reach += Double(followers) * (1 - parameters.overlap) * decay
            decay *= parameters.decayRate
        }
        return Int(reach)
    }
}
