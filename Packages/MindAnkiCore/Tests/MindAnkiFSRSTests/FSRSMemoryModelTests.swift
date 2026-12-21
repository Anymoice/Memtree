import Foundation
import Testing
import MindAnkiModels
@testable import MindAnkiFSRS

@Suite("FSRS-5 memory model")
struct FSRSMemoryModelTests {
    let w = FSRSParameters.defaultWeights

    @Test("Default weights have 19 entries")
    func weightCount() {
        #expect(w.count == 19)
        #expect(FSRSParameters.default.desiredRetention == 0.9)
    }

    @Test("Retrievability is 0.9 when elapsed == stability")
    func retrievabilityAtStability() {
        for s in [0.5, 1, 7.3, 120] {
            #expect(abs(FSRSMemoryModel.retrievability(elapsedDays: s, stability: s) - 0.9) < 1e-12)
        }
        #expect(FSRSMemoryModel.retrievability(elapsedDays: 0, stability: 3) == 1)
    }

    @Test("Interval equals stability at 90% retention")
    func intervalAtDefaultRetention() throws {
        let p = FSRSParameters.default
        #expect(FSRSMemoryModel.nextInterval(stability: 15.69105, parameters: p) == 16)
        #expect(FSRSMemoryModel.nextInterval(stability: 0.1, parameters: p) == 1)
        let capped = try FSRSParameters(maximumInterval: 30)
        #expect(FSRSMemoryModel.nextInterval(stability: 1000, parameters: capped) == 30)
    }

    @Test("Higher retention → shorter interval")
    func retentionMonotonic() throws {
        let p95 = try FSRSParameters(desiredRetention: 0.95)
        let p80 = try FSRSParameters(desiredRetention: 0.80)
        let s = 20.0
        #expect(FSRSMemoryModel.nextInterval(stability: s, parameters: p95) < FSRSMemoryModel.nextInterval(stability: s, parameters: p80))
    }

    @Test("Initial stability / difficulty follow w[0…5]")
    func initialState() {
        #expect(FSRSMemoryModel.initialStability(.again, weights: w) == 0.40255)
        #expect(FSRSMemoryModel.initialStability(.easy, weights: w) == 15.69105)
        let dGood = FSRSMemoryModel.initialDifficulty(.good, weights: w)
        #expect(abs(dGood - (7.1949 - exp(0.5345 * 2) + 1)) < 1e-12)
        let ds = Rating.allCases.map { FSRSMemoryModel.initialDifficulty($0, weights: w) }
        #expect(ds == ds.sorted(by: >), "easier first answers mean lower difficulty")
        #expect(ds.allSatisfy { (1...10).contains($0) })
    }

    @Test("Parameter validation")
    func validation() {
        #expect(throws: FSRSParameterError.invalidWeightCount(3)) { try FSRSParameters(weights: [1, 2, 3]) }
        #expect(throws: FSRSParameterError.retentionOutOfRange(0.5)) { try FSRSParameters(desiredRetention: 0.5) }
        #expect(throws: FSRSParameterError.invalidMaximumInterval(0)) { try FSRSParameters(maximumInterval: 0) }
    }
}
