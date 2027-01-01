/// Random numbers that are the same on every device and after every update, unlike Swift's own shuffling, which may change.
/// So a card shows the same problem again after a relaunch, and nothing about it has to be stored.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    /// A card's problem after `number` answers to it.
    public init(cardID: String, number: Int) {
        // FNV-1a. `Hasher` gives other values at each launch.
        let hash = "\(cardID)#\(number)".utf8.reduce(14_695_981_039_346_656_037 as UInt64) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        self.init(seed: hash)
    }

    /// SplitMix64.
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension RandomNumberGenerator {
    /// From 0 to `count` - 1. The lists are short, so the remainder's bias does not matter.
    mutating func index(below count: Int) -> Int { Int(next() % UInt64(count)) }

    mutating func shuffled<T>(_ items: [T]) -> [T] {
        var items = items
        for last in items.indices.dropFirst().reversed() { items.swapAt(last, index(below: last + 1)) }
        return items
    }
}
