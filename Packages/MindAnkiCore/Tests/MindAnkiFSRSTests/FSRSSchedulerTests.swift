import Foundation
import Testing
@testable import MindAnkiFSRS
import MindAnkiModels

@Suite("FSRS-5 scheduler")
struct FSRSSchedulerTests {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let noFuzz = FSRSScheduler(parameters: try! FSRSParameters(enableFuzz: false))
    let w = FSRSParameters.defaultWeights

    @Test func newCardInitialMemoryState() {
        let p = noFuzz.preview(FSRSCard(), now: t0)
        for outcome in p.all {
            #expect(abs(outcome.card.stability - w[outcome.rating.rawValue - 1]) < 1e-9)
            let d0 = min(max(w[4] - exp(w[5] * Double(outcome.rating.rawValue - 1)) + 1, 1), 10)
            #expect(abs(outcome.card.difficulty - d0) < 1e-9)
            #expect(outcome.card.reps == 1)
        }
        // D0(Good) = 7.1949 − e^(2·0.5345) + 1 ≈ 5.2825
        #expect(abs(p.good.card.difficulty - 5.28248) < 1e-4)
    }

    @Test func newCardLearningSteps() {
        let p = noFuzz.preview(FSRSCard(), now: t0)
        #expect(p.again.card.state == .learning && p.again.interval == 60)
        #expect(p.hard.card.state == .learning && p.hard.interval == 330) // (1m + 10m) / 2
        #expect(p.good.card.state == .learning && p.good.interval == 600 && p.good.card.learningSteps == 1)
        #expect(p.easy.card.state == .review)
        // Easy graduates with S0(Easy) = 15.69 → interval ≈ 16 days at 90 % retention.
        #expect(p.easy.card.scheduledDays == 16)
    }

    @Test func graduatesAfterLastStep() {
        var card = noFuzz.review(FSRSCard(), rating: .good, now: t0).card
        #expect(card.state == .learning)
        let t1 = t0.addingTimeInterval(600)
        let out = noFuzz.review(card, rating: .good, now: t1)
        card = out.card
        #expect(card.state == .review)
        #expect(card.scheduledDays >= 1)
        // Same-day review uses short-term stability: S' = S · e^{w17·(G−3+w18)}
        let expected = w[2] * exp(w[17] * (0 + w[18]))
        #expect(abs(card.stability - expected) < 1e-9)
    }

    @Test func reviewRecallIncreasesStability() {
        let card = FSRSCard(
            state: .review, dueAt: t0, stability: 10, difficulty: 5,
            scheduledDays: 10, reps: 5, lastReviewAt: t0.addingTimeInterval(-10 * 86_400)
        )
        let p = noFuzz.preview(card, now: t0)
        #expect(p.hard.card.stability > 10)
        #expect(p.good.card.stability > p.hard.card.stability)
        #expect(p.easy.card.stability > p.good.card.stability)
        #expect(p.hard.card.scheduledDays <= p.good.card.scheduledDays)
        #expect(p.good.card.scheduledDays < p.easy.card.scheduledDays)
        // Closed-form check of S'_r for Good at R(10, 10) = 0.9
        let r = 0.9
        let inc = exp(w[8]) * (11 - 5) * pow(10, -w[9]) * (exp(w[10] * (1 - r)) - 1)
        #expect(abs(p.good.card.stability - 10 * (inc + 1)) < 1e-6)
    }

    @Test func lapseGoesToRelearning() {
        let card = FSRSCard(
            state: .review, dueAt: t0, stability: 20, difficulty: 6,
            scheduledDays: 20, reps: 8, lapses: 1, lastReviewAt: t0.addingTimeInterval(-25 * 86_400)
        )
        let out = noFuzz.review(card, rating: .again, now: t0)
        #expect(out.card.state == .relearning)
        #expect(out.card.lapses == 2)
        #expect(out.interval == 600)
        #expect(out.card.stability < 20)
        #expect(out.card.difficulty > 6)
        #expect(out.log.stateBefore == .review)

        let back = noFuzz.review(out.card, rating: .good, now: t0.addingTimeInterval(600))
        #expect(back.card.state == .review)
    }

    @Test func difficultyMovesTowardsBoundsMonotonically() {
        let d = 5.0
        let dAgain = noFuzz.nextDifficulty(d, .again)
        let dGood = noFuzz.nextDifficulty(d, .good)
        let dEasy = noFuzz.nextDifficulty(d, .easy)
        #expect(dAgain > dGood && dGood > dEasy)
        for rating in Rating.allCases {
            var x = 1.0
            for _ in 0..<50 { x = noFuzz.nextDifficulty(x, rating) }
            #expect((1...10).contains(x))
        }
    }

    @Test func forgetStabilityIsCapped() {
        let s = noFuzz.forgetStability(d: 1, s: 1, r: 0.01)
        #expect(s <= 1 / exp(w[17] * w[18]) + 1e-12)
    }

    @Test func fuzzStaysInRangeAndIsDeterministic() {
        let fuzzy = FSRSScheduler()
        let card = FSRSCard(
            state: .review, dueAt: t0, stability: 30, difficulty: 5,
            scheduledDays: 30, reps: 5, lastReviewAt: t0.addingTimeInterval(-30 * 86_400)
        )
        let a = fuzzy.preview(card, now: t0, seed: 42)
        let b = fuzzy.preview(card, now: t0, seed: 42)
        #expect(a == b)
        let base = noFuzz.preview(card, now: t0).good.card.scheduledDays
        let range = FSRSScheduler.fuzzRange(interval: base, elapsedDays: 30, maximumInterval: 36_500)
        // Ordering adjustments may push good by +1 at most.
        #expect(a.good.card.scheduledDays >= range.lowerBound)
        #expect(a.good.card.scheduledDays <= range.upperBound + 1)
        #expect(fuzzy.review(card, rating: .good, now: t0, seed: 42) == a.good)
    }

    @Test func fuzzRangeReference() {
        #expect(FSRSScheduler.fuzzRange(interval: 1, elapsedDays: 0, maximumInterval: 100) == 1...1)
        // ivl 10: delta = 1 + 0.15·4.5 + 0.1·3 = 1.975 → [8, 12]
        #expect(FSRSScheduler.fuzzRange(interval: 10, elapsedDays: 0, maximumInterval: 100) == 8...12)
        #expect(FSRSScheduler.fuzzRange(interval: 100, elapsedDays: 0, maximumInterval: 50).upperBound == 50)
    }

    @Test func maximumIntervalRespected() {
        let sched = FSRSScheduler(parameters: try! FSRSParameters(maximumInterval: 30, enableFuzz: false))
        let card = FSRSCard(state: .review, stability: 500, difficulty: 3, scheduledDays: 300, reps: 10,
                            lastReviewAt: t0.addingTimeInterval(-300 * 86_400))
        for o in sched.preview(card, now: t0).all where o.card.state == .review {
            #expect(o.card.scheduledDays <= 30)
        }
    }

    @Test func noShortTermGraduatesImmediately() {
        let sched = FSRSScheduler(parameters: try! FSRSParameters(enableFuzz: false, enableShortTerm: false))
        let p = sched.preview(FSRSCard(), now: t0)
        #expect(p.all.allSatisfy { $0.card.state == .review })
        #expect(p.again.card.scheduledDays <= p.good.card.scheduledDays)
    }

    @Test func retrievabilityDecays() {
        let card = FSRSCard(state: .review, stability: 10, difficulty: 5, lastReviewAt: t0)
        #expect(abs(noFuzz.retrievability(of: card, at: t0.addingTimeInterval(10 * 86_400)) - 0.9) < 1e-9)
        #expect(noFuzz.retrievability(of: FSRSCard(), at: t0) == 0)
    }

    @Test func intervalLabels() {
        #expect(IntervalFormatter.short(30) == "<1m")
        #expect(IntervalFormatter.short(600) == "10m")
        #expect(IntervalFormatter.short(3 * 3600) == "3h")
        #expect(IntervalFormatter.short(2 * 86_400) == "2d")
        #expect(IntervalFormatter.short(91 * 86_400) == "3mo")
        #expect(IntervalFormatter.short(548 * 86_400) == "1.5y")
    }
}
