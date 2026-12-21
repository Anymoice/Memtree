import Foundation
import MindAnkiModels

/// FSRS-5 model parameters.
///
/// The full scheduler (state transitions, short-term steps, fuzz) lands in
/// milestone 1; this file pins down the parameter contract and the closed-form
/// memory formulas every other component relies on.
public struct FSRSParameters: Sendable, Hashable, Codable {
    /// Official FSRS-5 default weights `w[0] … w[18]`.
    public static let defaultWeights: [Double] = [
        0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046,
        1.54575, 0.1192, 1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315,
        2.9898, 0.51655, 0.6621,
    ]
    public static let weightCount = 19

    public var weights: [Double]
    /// Target probability of recall at the moment a card becomes due (0.70 … 0.99).
    public var desiredRetention: Double
    /// Upper bound for any interval, in days.
    public var maximumInterval: Int
    /// Randomise review intervals slightly to avoid "due clumps".
    public var enableFuzz: Bool
    /// Use (re)learning steps for intra-day scheduling (FSRS-5 short-term mode).
    public var enableShortTerm: Bool
    public var learningSteps: [TimeInterval]
    public var relearningSteps: [TimeInterval]

    public init(
        weights: [Double] = FSRSParameters.defaultWeights,
        desiredRetention: Double = 0.9,
        maximumInterval: Int = 36_500,
        enableFuzz: Bool = true,
        enableShortTerm: Bool = true,
        learningSteps: [TimeInterval] = [60, 600],
        relearningSteps: [TimeInterval] = [600]
    ) throws(FSRSParameterError) {
        guard weights.count == Self.weightCount else {
            throw .invalidWeightCount(weights.count)
        }
        guard weights.allSatisfy(\.isFinite) else { throw .nonFiniteWeight }
        guard (0.7...0.99).contains(desiredRetention) else {
            throw .retentionOutOfRange(desiredRetention)
        }
        guard maximumInterval >= 1 else { throw .invalidMaximumInterval(maximumInterval) }
        self.weights = weights
        self.desiredRetention = desiredRetention
        self.maximumInterval = maximumInterval
        self.enableFuzz = enableFuzz
        self.enableShortTerm = enableShortTerm
        self.learningSteps = learningSteps
        self.relearningSteps = relearningSteps
    }

    /// Default configuration (cannot fail).
    public static let `default`: FSRSParameters = {
        // swiftlint:disable:next force_try
        try! FSRSParameters()
    }()
}

public enum FSRSParameterError: Error, Sendable, Hashable {
    case invalidWeightCount(Int)
    case nonFiniteWeight
    case retentionOutOfRange(Double)
    case invalidMaximumInterval(Int)
}

/// Closed-form FSRS-5 memory model.
public enum FSRSMemoryModel {
    public static let decay: Double = -0.5
    /// `0.9^(1/decay) - 1`, chosen so that `R(t = S) = 0.9`.
    public static let factor: Double = 19.0 / 81.0

    public static let minDifficulty: Double = 1
    public static let maxDifficulty: Double = 10
    public static let minStability: Double = 0.01

    /// Probability of recall after `elapsedDays` for a memory of stability `stability`.
    public static func retrievability(elapsedDays: Double, stability: Double) -> Double {
        guard stability > 0 else { return 0 }
        return pow(1 + factor * max(elapsedDays, 0) / stability, decay)
    }

    /// Interval (days, unfuzzed) at which recall probability decays to `desiredRetention`.
    public static func nextInterval(stability: Double, parameters: FSRSParameters) -> Int {
        let raw = stability / factor * (pow(parameters.desiredRetention, 1 / decay) - 1)
        let rounded = Int(raw.rounded())
        return min(max(rounded, 1), parameters.maximumInterval)
    }

    /// `S0(G) = w[G-1]`.
    public static func initialStability(_ rating: Rating, weights: [Double]) -> Double {
        max(weights[rating.rawValue - 1], minStability)
    }

    /// `D0(G) = w4 - e^(w5·(G-1)) + 1`, clamped to [1, 10].
    public static func initialDifficulty(_ rating: Rating, weights: [Double]) -> Double {
        let d = weights[4] - exp(weights[5] * Double(rating.rawValue - 1)) + 1
        return clampDifficulty(d)
    }

    public static func clampDifficulty(_ d: Double) -> Double {
        min(max(d, minDifficulty), maxDifficulty)
    }
}
