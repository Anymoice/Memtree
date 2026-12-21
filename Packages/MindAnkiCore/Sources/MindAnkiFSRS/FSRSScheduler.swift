import Foundation
import MindAnkiModels

/// Scheduling-relevant snapshot of a card (decoupled from the persistence record).
public struct FSRSCard: Sendable, Hashable, Codable {
    public var state: CardState
    public var dueAt: Date
    public var stability: Double
    public var difficulty: Double
    public var elapsedDays: Int
    public var scheduledDays: Int
    /// Index of the current (re)learning step.
    public var learningSteps: Int
    public var reps: Int
    public var lapses: Int
    public var lastReviewAt: Date?

    public init(
        state: CardState = .new,
        dueAt: Date = .now,
        stability: Double = 0,
        difficulty: Double = 0,
        elapsedDays: Int = 0,
        scheduledDays: Int = 0,
        learningSteps: Int = 0,
        reps: Int = 0,
        lapses: Int = 0,
        lastReviewAt: Date? = nil
    ) {
        self.state = state
        self.dueAt = dueAt
        self.stability = stability
        self.difficulty = difficulty
        self.elapsedDays = elapsedDays
        self.scheduledDays = scheduledDays
        self.learningSteps = learningSteps
        self.reps = reps
        self.lapses = lapses
        self.lastReviewAt = lastReviewAt
    }
}

/// Outcome of grading a card with one rating.
public struct FSRSOutcome: Sendable, Hashable {
    public var rating: Rating
    /// Card state after the review.
    public var card: FSRSCard
    /// Time from `now` until the card is due again.
    public var interval: TimeInterval
    /// Data for the `review_logs` row.
    public var log: FSRSLogEntry
}

public struct FSRSLogEntry: Sendable, Hashable {
    public var rating: Rating
    public var stateBefore: CardState
    public var stabilityBefore: Double
    public var difficultyBefore: Double
    public var elapsedDays: Int
    public var scheduledDays: Int
    public var reviewedAt: Date
}

/// All four possible outcomes, computed together so the interval labels on the
/// buttons are exactly what will be applied (`hard ≤ good < easy` is enforced).
public struct FSRSPreview: Sendable, Hashable {
    public var again: FSRSOutcome
    public var hard: FSRSOutcome
    public var good: FSRSOutcome
    public var easy: FSRSOutcome

    public subscript(rating: Rating) -> FSRSOutcome {
        switch rating {
        case .again: again
        case .hard: hard
        case .good: good
        case .easy: easy
        }
    }

    public var all: [FSRSOutcome] { [again, hard, good, easy] }
}

/// Complete FSRS-5 scheduler with short-term (re)learning steps and interval fuzz.
///
/// Formulas follow the reference implementation (open-spaced-repetition FSRS-5):
/// - `S'_r = S · (e^{w8} · (11−D) · S^{−w9} · (e^{w10(1−R)} − 1) · hardPenalty · easyBonus + 1)`
/// - `S'_f = min(w11 · D^{−w12} · ((S+1)^{w13} − 1) · e^{w14(1−R)}, S / e^{w17·w18})`
/// - `S'_short = S · e^{w17 · (G − 3 + w18)}`
/// - `D' = w7 · D0(4) + (1−w7) · (D − w6(G−3) · (10−D)/9)`
public struct FSRSScheduler: Sendable {
    public var parameters: FSRSParameters

    public init(parameters: FSRSParameters = .default) {
        self.parameters = parameters
    }

    private var w: [Double] { parameters.weights }

    // MARK: Public API

    /// Computes the outcome of all four ratings at `now`.
    /// - Parameter seed: makes fuzz deterministic (use the card id) so a preview
    ///   and the subsequent `review` agree.
    public func preview(_ card: FSRSCard, now: Date, seed: UInt64 = 0) -> FSRSPreview {
        var outcomes = Rating.allCases.map { schedule(card, rating: $0, now: now) }

        // Enforce monotonic day intervals between the long-term outcomes.
        let reviewIdx = outcomes.indices.filter { outcomes[$0].card.state == .review }
        if reviewIdx.count > 1 {
            var days = outcomes.map(\.card.scheduledDays)
            if let h = reviewIdx.first(where: { outcomes[$0].rating == .hard }),
               let g = reviewIdx.first(where: { outcomes[$0].rating == .good }) {
                days[h] = min(days[h], days[g])
                days[g] = max(days[g], days[h] + 1)
            }
            if let g = reviewIdx.first(where: { outcomes[$0].rating == .good }),
               let e = reviewIdx.first(where: { outcomes[$0].rating == .easy }) {
                days[e] = max(days[e], days[g] + 1)
            }
            for i in reviewIdx {
                var d = min(days[i], parameters.maximumInterval)
                if parameters.enableFuzz {
                    d = fuzzed(d, elapsed: card.elapsedDaysSince(now), seed: seed &+ UInt64(outcomes[i].rating.rawValue) &+ UInt64(card.reps) &* 31)
                }
                setReviewInterval(&outcomes[i], days: d, now: now)
            }
        } else {
            for i in reviewIdx where parameters.enableFuzz {
                let d = fuzzed(outcomes[i].card.scheduledDays, elapsed: card.elapsedDaysSince(now), seed: seed &+ UInt64(i))
                setReviewInterval(&outcomes[i], days: d, now: now)
            }
        }
        return FSRSPreview(again: outcomes[0], hard: outcomes[1], good: outcomes[2], easy: outcomes[3])
    }

    /// Grades a card.
    public func review(_ card: FSRSCard, rating: Rating, now: Date, seed: UInt64 = 0) -> FSRSOutcome {
        preview(card, now: now, seed: seed)[rating]
    }

    /// Current probability of recall (0 for new cards).
    public func retrievability(of card: FSRSCard, at now: Date) -> Double {
        guard card.state != .new, let last = card.lastReviewAt else { return 0 }
        let elapsed = max(now.timeIntervalSince(last) / 86_400, 0)
        return FSRSMemoryModel.retrievability(elapsedDays: elapsed, stability: card.stability)
    }

    // MARK: Memory model

    func nextDifficulty(_ d: Double, _ rating: Rating) -> Double {
        let delta = -w[6] * (Double(rating.rawValue) - 3)
        let damped = d + delta * (10 - d) / 9
        let target = w[4] - exp(w[5] * 3) + 1 // D0(Easy), unclamped (reference impl.)
        return FSRSMemoryModel.clampDifficulty(w[7] * target + (1 - w[7]) * damped)
    }

    func recallStability(d: Double, s: Double, r: Double, rating: Rating) -> Double {
        let hardPenalty = rating == .hard ? w[15] : 1
        let easyBonus = rating == .easy ? w[16] : 1
        let inc = exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hardPenalty * easyBonus
        return max(s * (inc + 1), FSRSMemoryModel.minStability)
    }

    func forgetStability(d: Double, s: Double, r: Double) -> Double {
        let long = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
        let shortCap = s / exp(w[17] * w[18])
        return max(min(long, shortCap), FSRSMemoryModel.minStability)
    }

    func shortTermStability(s: Double, rating: Rating) -> Double {
        max(s * exp(w[17] * (Double(rating.rawValue) - 3 + w[18])), FSRSMemoryModel.minStability)
    }

    // MARK: State machine

    private func schedule(_ card: FSRSCard, rating: Rating, now: Date) -> FSRSOutcome {
        let elapsed = card.elapsedDaysSince(now)
        let elapsedReal = card.lastReviewAt.map { max(now.timeIntervalSince($0) / 86_400, 0) } ?? 0
        var next = card
        next.reps += 1
        next.lastReviewAt = now
        next.elapsedDays = elapsed

        // 1) Memory state
        switch card.state {
        case .new:
            next.stability = FSRSMemoryModel.initialStability(rating, weights: w)
            next.difficulty = FSRSMemoryModel.initialDifficulty(rating, weights: w)
        case .learning, .relearning, .review:
            let s = max(card.stability, FSRSMemoryModel.minStability)
            let d = card.difficulty == 0 ? FSRSMemoryModel.initialDifficulty(.good, weights: w) : card.difficulty
            if elapsedReal < 1 {
                next.stability = shortTermStability(s: s, rating: rating)
            } else {
                let r = FSRSMemoryModel.retrievability(elapsedDays: elapsedReal, stability: s)
                next.stability = rating == .again
                    ? forgetStability(d: d, s: s, r: r)
                    : recallStability(d: d, s: s, r: r, rating: rating)
            }
            next.difficulty = nextDifficulty(d, rating)
        }

        // 2) Next interval / state
        var interval: TimeInterval
        let useSteps = parameters.enableShortTerm
        switch card.state {
        case .new, .learning, .relearning:
            let steps = card.state == .relearning ? parameters.relearningSteps : parameters.learningSteps
            let step = card.state == .new ? 0 : card.learningSteps
            if !useSteps || steps.isEmpty || (step >= steps.count && card.state != .new) {
                interval = graduate(&next, rating: rating)
                break
            }
            switch rating {
            case .again:
                next.state = card.state == .relearning ? .relearning : .learning
                next.learningSteps = 0
                interval = steps[0]
            case .hard:
                next.state = card.state == .relearning ? .relearning : .learning
                next.learningSteps = step
                if step == 0 && steps.count == 1 {
                    interval = steps[0] * 1.5
                } else if step == 0 {
                    interval = (steps[0] + steps[1]) / 2
                } else {
                    interval = steps[min(step, steps.count - 1)]
                }
            case .good:
                if step + 1 >= steps.count {
                    interval = graduate(&next, rating: rating)
                } else {
                    next.state = card.state == .relearning ? .relearning : .learning
                    next.learningSteps = step + 1
                    interval = steps[step + 1]
                }
            case .easy:
                interval = graduate(&next, rating: rating)
            }
            if next.state != .review { next.scheduledDays = 0 }
        case .review:
            if rating == .again {
                next.lapses += 1
                if useSteps, let first = parameters.relearningSteps.first {
                    next.state = .relearning
                    next.learningSteps = 0
                    next.scheduledDays = 0
                    interval = first
                } else {
                    interval = graduate(&next, rating: rating)
                }
            } else {
                interval = graduate(&next, rating: rating)
            }
        }

        next.dueAt = now.addingTimeInterval(interval)
        let log = FSRSLogEntry(
            rating: rating,
            stateBefore: card.state,
            stabilityBefore: card.stability,
            difficultyBefore: card.difficulty,
            elapsedDays: elapsed,
            scheduledDays: next.scheduledDays,
            reviewedAt: now
        )
        return FSRSOutcome(rating: rating, card: next, interval: interval, log: log)
    }

    /// Moves the card to `review` with an unfuzzed day interval from its stability.
    private func graduate(_ card: inout FSRSCard, rating: Rating) -> TimeInterval {
        card.state = .review
        card.learningSteps = 0
        let days = FSRSMemoryModel.nextInterval(stability: card.stability, parameters: parameters)
        card.scheduledDays = days
        return TimeInterval(days) * 86_400
    }

    private func setReviewInterval(_ outcome: inout FSRSOutcome, days: Int, now: Date) {
        outcome.card.scheduledDays = days
        outcome.log.scheduledDays = days
        outcome.interval = TimeInterval(days) * 86_400
        outcome.card.dueAt = now.addingTimeInterval(outcome.interval)
    }

    // MARK: Fuzz

    /// Reference FSRS fuzz ranges: ±15 % for 2.5–7 d, ±10 % for 7–20 d, ±5 % beyond.
    public static func fuzzRange(interval: Int, elapsedDays: Int, maximumInterval: Int) -> ClosedRange<Int> {
        let ivl = Double(interval)
        guard ivl >= 2.5 else { return interval...interval }
        let ranges: [(start: Double, end: Double, factor: Double)] = [
            (2.5, 7, 0.15), (7, 20, 0.1), (20, .infinity, 0.05),
        ]
        var delta = 1.0
        for r in ranges {
            delta += r.factor * max(min(ivl, r.end) - r.start, 0)
        }
        var lo = Int((ivl - delta).rounded())
        var hi = Int((ivl + delta).rounded())
        lo = max(2, lo)
        if interval > elapsedDays { lo = max(lo, elapsedDays + 1) }
        hi = min(hi, maximumInterval)
        lo = min(lo, hi)
        return lo...hi
    }

    private func fuzzed(_ days: Int, elapsed: Int, seed: UInt64) -> Int {
        let range = Self.fuzzRange(interval: days, elapsedDays: elapsed, maximumInterval: parameters.maximumInterval)
        guard range.lowerBound < range.upperBound else { return range.lowerBound }
        var rng = SplitMix64(seed: seed ^ 0x9E37_79B9_7F4A_7C15)
        return Int.random(in: range, using: &rng)
    }
}

extension FSRSCard {
    /// Whole days since the last review (0 for never-reviewed cards).
    func elapsedDaysSince(_ now: Date) -> Int {
        guard let last = lastReviewAt else { return 0 }
        return max(Int((now.timeIntervalSince(last) / 86_400).rounded(.down)), 0)
    }
}

/// Small deterministic PRNG for reproducible fuzz.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Human-friendly interval label for the rating buttons: `<1m`, `10m`, `3h`, `2d`, `3.5mo`, `1.2y`.
public enum IntervalFormatter {
    public static func short(_ interval: TimeInterval) -> String {
        let minutes = interval / 60
        if minutes < 1 { return "<1m" }
        if minutes < 60 { return "\(Int(minutes.rounded()))m" }
        let hours = minutes / 60
        if hours < 24 { return "\(Int(hours.rounded()))h" }
        let days = hours / 24
        if days < 30 { return "\(Int(days.rounded()))d" }
        let months = days / 30.4375
        if months < 12 { return trim(months) + "mo" }
        return trim(days / 365.25) + "y"
    }

    private static func trim(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }
}
