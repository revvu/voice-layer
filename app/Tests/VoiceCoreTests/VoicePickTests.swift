import Foundation
import Testing
@testable import VoiceCore

/// A seeded random source (SplitMix64), so a table of picks is the same on every run.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The rule that gives a place its voice: at random among the voices the fewest places hold.
@Suite struct VoicePickTests {
    struct Row: Sendable {
        let candidates: [String]
        let holders: [String: Int]
        /// Every voice the pick may be; empty means nil.
        let allowed: Set<String>
    }

    static let table: [Row] = [
        // Free candidates: the pick is always free.
        Row(candidates: ["a", "b", "c"], holders: [:], allowed: ["a", "b", "c"]),
        Row(candidates: ["a", "b", "c"], holders: ["a": 1], allowed: ["b", "c"]),
        Row(candidates: ["a", "b", "c"], holders: ["a": 1, "c": 2], allowed: ["b"]),
        // A held voice that is not a candidate changes nothing.
        Row(candidates: ["a", "b"], holders: ["z": 3], allowed: ["a", "b"]),
        // None free: among the least held.
        Row(candidates: ["a", "b", "c"], holders: ["a": 2, "b": 1, "c": 1], allowed: ["b", "c"]),
        Row(candidates: ["a", "b"], holders: ["a": 1, "b": 3], allowed: ["a"]),
        // No candidates: nil.
        Row(candidates: [], holders: [:], allowed: []),
        Row(candidates: [], holders: ["a": 1], allowed: []),
    ]

    @Test(arguments: table) func thePickIsAmongTheLeastHeldCandidates(_ row: Row) {
        var random = SeededRandom(7)
        var seen: Set<String> = []
        for _ in 0..<200 {
            let pick = VoicePick.pick(candidates: row.candidates, holders: row.holders, random: &random)
            if row.allowed.isEmpty {
                #expect(pick == nil)
            } else {
                #expect(pick.map(row.allowed.contains) == true)
                if let pick { seen.insert(pick) }
            }
        }
        // At random: every allowed voice comes up.
        #expect(seen == row.allowed)
    }

    @Test func theSameSeedGivesTheSamePicks() {
        func picks(_ seed: UInt64) -> [String?] {
            var random = SeededRandom(seed)
            return (0..<20).map { _ in VoicePick.pick(candidates: ["a", "b", "c", "d"], holders: ["a": 1], random: &random) }
        }
        #expect(picks(42) == picks(42))
    }
}
