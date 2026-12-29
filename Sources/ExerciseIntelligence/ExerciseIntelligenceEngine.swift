import Foundation

/// The deterministic metadata needed to compare two canonical exercises.
///
/// `CanonicalExerciseIdentity` deliberately contains only identity and display
/// aliases. This profile is the local, versioned input for equivalence; the
/// engine never infers an exercise's muscles or movement from its name.
public struct ExerciseIntelligenceProfile: Codable, Equatable, Sendable {
    public let exerciseID: CanonicalExerciseID
    public let equipment: String
    public let movementPatterns: [String]
    public let primaryMuscles: [MuscleContribution]
    public let secondaryMuscles: [MuscleContribution]
    public let supportedGoals: [TrainingGoal]
    public let repRange: TrainingRepRange?
    public let estimatedMinutes: Int
    public let fatigueCost: Double
    public let complexityCost: Double

    public init(
        exerciseID: CanonicalExerciseID,
        equipment: String,
        movementPatterns: [String],
        primaryMuscles: [MuscleContribution],
        secondaryMuscles: [MuscleContribution] = [],
        supportedGoals: [TrainingGoal] = TrainingGoal.allCases,
        repRange: TrainingRepRange? = nil,
        estimatedMinutes: Int = 5,
        fatigueCost: Double = 0.5,
        complexityCost: Double = 0.5
    ) {
        self.exerciseID = exerciseID
        self.equipment = equipment
        self.movementPatterns = movementPatterns
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.supportedGoals = supportedGoals
        self.repRange = repRange
        self.estimatedMinutes = max(0, estimatedMinutes)
        self.fatigueCost = Self.clamp(fatigueCost)
        self.complexityCost = Self.clamp(complexityCost)
    }

    /// Primary and supporting contributions remain separately inspectable.
    public var allMuscleContributions: [MuscleContribution] {
        Self.mergeContributions(primaryMuscles + secondaryMuscles)
    }

    private static func clamp(_ value: Double) -> Double {
        min(1, max(0, value.isFinite ? value : 0))
    }

    private static func mergeContributions(_ values: [MuscleContribution]) -> [MuscleContribution] {
        var merged: [String: Double] = [:]
        for contribution in values {
            let muscleID = NormalizedExerciseValue.muscle(contribution.muscleID)
            guard !muscleID.isEmpty, contribution.weight.isFinite, contribution.weight > 0 else { continue }
            let weight = merged[muscleID, default: 0] + contribution.weight
            guard weight.isFinite else { return [] }
            merged[muscleID] = weight
        }
        return merged.keys.sorted().map { MuscleContribution(muscleID: $0, weight: merged[$0] ?? 0) }
    }
}

/// User/session context that changes ranking without changing identity.
public struct ExerciseSubstitutionContext: Equatable, Sendable {
    public let goal: TrainingGoal?
    public let requestedRepRange: TrainingRepRange?
    public let availableMinutes: Int?
    public let fatigueBudget: Double?
    public let historicalExerciseIDs: Set<CanonicalExerciseID>
    public let preferredEquipment: Set<String>
    public let preferredExerciseIDs: Set<CanonicalExerciseID>

    public init(
        goal: TrainingGoal? = nil,
        requestedRepRange: TrainingRepRange? = nil,
        availableMinutes: Int? = nil,
        fatigueBudget: Double? = nil,
        historicalExerciseIDs: Set<CanonicalExerciseID> = [],
        preferredEquipment: Set<String> = [],
        preferredExerciseIDs: Set<CanonicalExerciseID> = []
    ) {
        self.goal = goal
        self.requestedRepRange = requestedRepRange
        self.availableMinutes = availableMinutes
        self.fatigueBudget = fatigueBudget.map { min(1, max(0, $0.isFinite ? $0 : 0)) }
        self.historicalExerciseIDs = historicalExerciseIDs
        self.preferredEquipment = Set(preferredEquipment.map(NormalizedExerciseValue.equipment))
        self.preferredExerciseIDs = preferredExerciseIDs
    }

    public static let unconstrained = ExerciseSubstitutionContext()
}

/// The engine's result for an identity lookup. It returns the contract type so
/// callers retain the distinction between resolved, ambiguous, and unresolved.
public struct ExerciseIdentityEngine: Sendable {
    public let catalogue: ExerciseIdentityCatalog
    public let profiles: [CanonicalExerciseID: ExerciseIntelligenceProfile]
    private let cataloguedIDs: Set<CanonicalExerciseID>
    private let ambiguousProfileIDs: Set<CanonicalExerciseID>

    public init(catalogue: ExerciseIdentityCatalog, profiles: [ExerciseIntelligenceProfile]) {
        self.catalogue = catalogue
        self.cataloguedIDs = Set(catalogue.entries.map(\.id))

        let groupedProfiles = Dictionary(grouping: profiles, by: \.exerciseID)
        let ambiguousProfileIDs = Set(groupedProfiles.compactMap { key, values in
            values.count > 1 ? key : nil
        })
        self.ambiguousProfileIDs = ambiguousProfileIDs
        self.profiles = groupedProfiles
            .filter { !ambiguousProfileIDs.contains($0.key) }
            .reduce(into: [CanonicalExerciseID: ExerciseIntelligenceProfile]()) { result, item in
                result[item.key] = item.value[0]
            }
    }

    public func resolveIdentity(_ label: String) -> ExerciseResolution {
        let normalized = NormalizedExerciseValue.token(label)
        guard !normalized.isEmpty else {
            return ExerciseResolution(input: label, kind: .unresolved)
        }

        // Resolve against the catalog locally so repeated aliases on one entry
        // cannot turn a valid identity into a false ambiguity. Distinct
        // canonical IDs remain ambiguous and are deliberately not guessed.
        let matches = catalogue.entries.compactMap { entry -> CanonicalExerciseID? in
            let values = [entry.id.rawValue, entry.displayName] + entry.aliases
            return values.contains(where: { NormalizedExerciseValue.token($0) == normalized }) ? entry.id : nil
        }
        let uniqueMatches = Set(matches).sorted { $0.rawValue < $1.rawValue }
        if uniqueMatches.count == 1 {
            return ExerciseResolution(input: label, kind: .resolved, canonicalID: uniqueMatches[0])
        }
        if uniqueMatches.count > 1 {
            return ExerciseResolution(input: label, kind: .ambiguous, candidates: uniqueMatches)
        }
        return ExerciseResolution(input: label, kind: .unresolved)
    }

    public func profile(for exerciseID: CanonicalExerciseID) -> ExerciseIntelligenceProfile? {
        guard cataloguedIDs.contains(exerciseID), !ambiguousProfileIDs.contains(exerciseID) else { return nil }
        return profiles[exerciseID]
    }

    public func muscleContributions(for exerciseID: CanonicalExerciseID) -> [MuscleContribution] {
        guard cataloguedIDs.contains(exerciseID), !ambiguousProfileIDs.contains(exerciseID) else {
            return []
        }
        return profiles[exerciseID]?.allMuscleContributions ?? []
    }
}

/// Pure deterministic exercise-equivalence and substitution policy.
public struct ExerciseIntelligenceEngine: ExerciseEquivalencePolicy, Sendable {
    public let identity: ExerciseIdentityEngine

    public init(catalogue: ExerciseIdentityCatalog, profiles: [ExerciseIntelligenceProfile]) {
        self.identity = ExerciseIdentityEngine(catalogue: catalogue, profiles: profiles)
    }

    public var catalogue: ExerciseIdentityCatalog { identity.catalogue }

    public func resolveIdentity(_ label: String) -> ExerciseResolution {
        identity.resolveIdentity(label)
    }

    public func profile(for exerciseID: CanonicalExerciseID) -> ExerciseIntelligenceProfile? {
        identity.profile(for: exerciseID)
    }

    public func muscleContributions(for exerciseID: CanonicalExerciseID) -> [MuscleContribution] {
        identity.muscleContributions(for: exerciseID)
    }

    /// Satisfies the shared policy contract with no unprovided preferences.
    public func alternatives(
        for original: CanonicalExerciseID,
        constraints: TrainingConstraintSet
    ) -> [SubstitutionCandidate] {
        alternatives(for: original, constraints: constraints, context: .unconstrained)
    }

    public func alternatives(
        for original: CanonicalExerciseID,
        constraints: TrainingConstraintSet,
        context: ExerciseSubstitutionContext
    ) -> [SubstitutionCandidate] {
        guard let source = profile(for: original), isUsable(source) else { return [] }
        if context.availableMinutes.map({ $0 <= 0 }) == true { return [] }

        let normalizedConstraints = NormalizedExerciseConstraints(constraints)
        guard normalizedConstraints.isSafeToEvaluate else { return [] }
        return identity.profiles.values
            .filter { $0.exerciseID != original }
            .filter { candidate in
                identity.catalogue.entries.contains { entry in entry.id == candidate.exerciseID }
            }
            .filter { isUsable($0) }
            .filter { candidate in
                !normalizedConstraints.excludedExerciseIDs.contains(candidate.exerciseID)
            }
            .filter { candidate in
                normalizedConstraints.availableEquipment.isEmpty ||
                    normalizedConstraints.availableEquipment.contains(NormalizedExerciseValue.equipment(candidate.equipment))
            }
            .filter { candidate in
                normalizedConstraints.excludedMovementPatterns.isDisjoint(
                    with: Set(candidate.movementPatterns.map(NormalizedExerciseValue.movement))
                )
            }
            .map { candidate in
                makeCandidate(from: source, to: candidate, context: context)
            }
            .sorted(by: stableCandidateOrder)
    }

    public func rankedAlternatives(
        for original: CanonicalExerciseID,
        constraints: TrainingConstraintSet = TrainingConstraintSet(),
        context: ExerciseSubstitutionContext = .unconstrained
    ) -> [SubstitutionCandidate] {
        alternatives(for: original, constraints: constraints, context: context)
    }

    private func isUsable(_ profile: ExerciseIntelligenceProfile) -> Bool {
        !NormalizedExerciseValue.equipment(profile.equipment).isEmpty &&
            !profile.movementPatterns.map(NormalizedExerciseValue.movement).filter { !$0.isEmpty }.isEmpty &&
            profile.allMuscleContributions.contains { $0.weight.isFinite && $0.weight > 0 } &&
            profile.estimatedMinutes > 0 &&
            profile.repRange.map { $0.minimum >= 0 && $0.minimum <= $0.maximum } ?? true &&
            !profile.supportedGoals.isEmpty
    }

    private func makeCandidate(
        from source: ExerciseIntelligenceProfile,
        to candidate: ExerciseIntelligenceProfile,
        context: ExerciseSubstitutionContext
    ) -> SubstitutionCandidate {
        let components = scoreComponents(from: source, to: candidate, context: context)
        // Ranking prioritises a safe, usable replacement over a superficially
        // similar movement. User preference and fatigue/time fit must be able
        // to change the outcome, while complexity remains a meaningful cost
        // when no preference or workload context is available.
        let score = roundedScore(
            0.22 * components.movementPatternOverlap +
            0.20 * components.weightedMuscleSimilarity +
            0.07 * components.goalAndRepFit +
            0.09 * components.historicalContinuity +
            0.12 * components.userPreference +
            0.08 * components.fatigueAndTimeCompatibility +
            0.22 * (1 - components.noveltyOrComplexityCost)
        )

        return SubstitutionCandidate(
            replacementExerciseID: candidate.exerciseID,
            equivalenceScore: score,
            components: components,
            confidence: .estimatedLowConfidence,
            compromise: compromiseText(from: source, to: candidate, components: components),
            // A different exercise always starts a separate load history.
            requiresIndependentLoadCalibration: true
        )
    }

    private func scoreComponents(
        from source: ExerciseIntelligenceProfile,
        to candidate: ExerciseIntelligenceProfile,
        context: ExerciseSubstitutionContext
    ) -> EquivalenceScoreComponents {
        let sourcePatterns = Set(source.movementPatterns.map(NormalizedExerciseValue.movement).filter { !$0.isEmpty })
        let candidatePatterns = Set(candidate.movementPatterns.map(NormalizedExerciseValue.movement).filter { !$0.isEmpty })
        let patternOverlap = jaccard(sourcePatterns, candidatePatterns)
        let muscleSimilarity = weightedMuscleSimilarity(source.allMuscleContributions, candidate.allMuscleContributions)
        let goalRepFit = goalAndRepFit(candidate, context: context)
        let historical = context.historicalExerciseIDs.isEmpty ? 0.5 : (context.historicalExerciseIDs.contains(candidate.exerciseID) ? 1 : 0.35)
        let equipment = NormalizedExerciseValue.equipment(candidate.equipment)
        let preference = context.preferredExerciseIDs.contains(candidate.exerciseID) || context.preferredEquipment.contains(equipment) ? 1 : 0.5
        let fatigue = fatigueAndTimeFit(candidate, context: context)

        return EquivalenceScoreComponents(
            movementPatternOverlap: patternOverlap,
            weightedMuscleSimilarity: muscleSimilarity,
            goalAndRepFit: goalRepFit,
            historicalContinuity: historical,
            userPreference: preference,
            fatigueAndTimeCompatibility: fatigue,
            noveltyOrComplexityCost: candidate.complexityCost
        )
    }

    private func goalAndRepFit(_ candidate: ExerciseIntelligenceProfile, context: ExerciseSubstitutionContext) -> Double {
        let goalFit: Double
        if let goal = context.goal {
            goalFit = candidate.supportedGoals.contains(goal) ? 1 : (candidate.supportedGoals.contains(.generalFitness) ? 0.6 : 0)
        } else {
            goalFit = 0.5
        }

        let repFit: Double
        if let requested = context.requestedRepRange, let candidateRange = candidate.repRange {
            guard requested.minimum >= 0, requested.minimum <= requested.maximum,
                  candidateRange.minimum >= 0, candidateRange.minimum <= candidateRange.maximum else { return 0 }
            let overlap = max(0, Double(min(requested.maximum, candidateRange.maximum)) - Double(max(requested.minimum, candidateRange.minimum)) + 1)
            let union = Double(max(requested.maximum, candidateRange.maximum)) - Double(min(requested.minimum, candidateRange.minimum)) + 1
            repFit = union > 0 ? overlap / union : 0
        } else {
            repFit = 0.5
        }
        return roundedScore((goalFit + repFit) / 2)
    }

    private func fatigueAndTimeFit(_ candidate: ExerciseIntelligenceProfile, context: ExerciseSubstitutionContext) -> Double {
        let timeFit: Double
        if let availableMinutes = context.availableMinutes {
            guard availableMinutes > 0 else { return 0 }
            timeFit = min(1, Double(availableMinutes) / Double(max(1, candidate.estimatedMinutes)))
        } else {
            timeFit = 0.5
        }

        let fatigueFit: Double
        if let fatigueBudget = context.fatigueBudget {
            fatigueFit = candidate.fatigueCost <= fatigueBudget
                ? 1
                : max(0, 1 - ((candidate.fatigueCost - fatigueBudget) / max(0.01, 1 - fatigueBudget)))
        } else {
            fatigueFit = 0.5
        }
        return roundedScore((timeFit + fatigueFit) / 2)
    }

    private func compromiseText(
        from source: ExerciseIntelligenceProfile,
        to candidate: ExerciseIntelligenceProfile,
        components: EquivalenceScoreComponents
    ) -> String {
        var compromises: [String] = []
        let sourceEquipment = NormalizedExerciseValue.equipment(source.equipment)
        let candidateEquipment = NormalizedExerciseValue.equipment(candidate.equipment)
        if sourceEquipment != candidateEquipment {
            compromises.append("Equipment changes from \(source.equipment) to \(candidate.equipment).")
        }
        if components.movementPatternOverlap < 1 {
            compromises.append("Movement-pattern overlap is \(percentage(components.movementPatternOverlap)); verify the intended emphasis.")
        }
        if components.weightedMuscleSimilarity < 0.8 {
            compromises.append("Muscle emphasis differs; primary and secondary contributions remain catalogue-defined.")
        }
        if components.goalAndRepFit < 0.8 {
            compromises.append("Goal or rep-range fit is not exact.")
        }
        if components.fatigueAndTimeCompatibility < 0.8 {
            compromises.append("Time or fatigue compatibility is reduced.")
        }
        compromises.append("Load history is not transferred; calibrate this exercise independently.")
        return compromises.joined(separator: " ")
    }

    private func stableCandidateOrder(_ lhs: SubstitutionCandidate, _ rhs: SubstitutionCandidate) -> Bool {
        if lhs.equivalenceScore != rhs.equivalenceScore {
            return lhs.equivalenceScore > rhs.equivalenceScore
        }
        return lhs.replacementExerciseID.rawValue < rhs.replacementExerciseID.rawValue
    }

    private func jaccard(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty || !rhs.isEmpty else { return 0 }
        let union = lhs.union(rhs)
        return union.isEmpty ? 0 : Double(lhs.intersection(rhs).count) / Double(union.count)
    }

    private func weightedMuscleSimilarity(_ lhs: [MuscleContribution], _ rhs: [MuscleContribution]) -> Double {
        let left = Dictionary(grouping: lhs, by: { NormalizedExerciseValue.muscle($0.muscleID) })
            .mapValues { $0.reduce(0) { $0 + max(0, $1.weight) } }
        let right = Dictionary(grouping: rhs, by: { NormalizedExerciseValue.muscle($0.muscleID) })
            .mapValues { $0.reduce(0) { $0 + max(0, $1.weight) } }
        let keys = Set(left.keys).union(right.keys).filter { !$0.isEmpty }.sorted()
        guard let scale = keys.map({ max(left[$0] ?? 0, right[$0] ?? 0) }).max(),
              scale.isFinite, scale > 0 else { return 0 }
        let denominator = keys.reduce(0) { $0 + max(left[$1] ?? 0, right[$1] ?? 0) / scale }
        guard denominator > 0 else { return 0 }
        let numerator = keys.reduce(0) { $0 + min(left[$1] ?? 0, right[$1] ?? 0) / scale }
        return roundedScore(numerator / denominator)
    }

    private func percentage(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func roundedScore(_ value: Double) -> Double {
        let clamped = min(1, max(0, value.isFinite ? value : 0))
        return (clamped * 1_000_000).rounded() / 1_000_000
    }
}

private struct NormalizedExerciseConstraints {
    let excludedExerciseIDs: Set<CanonicalExerciseID>
    let availableEquipment: Set<String>
    let excludedMovementPatterns: Set<String>
    let hasEquipmentConstraint: Bool

    var isSafeToEvaluate: Bool {
        !hasEquipmentConstraint || !availableEquipment.isEmpty
    }

    init(_ constraints: TrainingConstraintSet) {
        excludedExerciseIDs = constraints.excludedExerciseIDs
        let normalizedEquipment = constraints.availableEquipment.map(NormalizedExerciseValue.equipment)
        let includesUnconstrainedEquipment = normalizedEquipment.contains(NormalizedExerciseValue.unconstrainedEquipment)
        hasEquipmentConstraint = !constraints.availableEquipment.isEmpty && !includesUnconstrainedEquipment
        availableEquipment = includesUnconstrainedEquipment
            ? []
            : Set(normalizedEquipment.filter { !$0.isEmpty })
        excludedMovementPatterns = Set(constraints.excludedMovementPatterns.map(NormalizedExerciseValue.movement).filter { !$0.isEmpty })
    }
}

enum NormalizedExerciseValue {
    static func token(_ value: String) -> String {
        value.lowercased(with: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func equipment(_ value: String) -> String {
        let value = token(value)
        switch value {
        case "any", "any equipment": return unconstrainedEquipment
        case "dumbbells", "dumbbell set": return "dumbbell"
        case "kettlebells": return "kettlebell"
        case "barbells": return "barbell"
        case "machines": return "machine"
        case "cables", "cable machine": return "cable"
        case "body weight", "bodyweight", "no equipment": return "bodyweight"
        default: return value
        }
    }

    static let unconstrainedEquipment = "__any_equipment__"

    static func movement(_ value: String) -> String {
        token(value)
    }

    static func muscle(_ value: String) -> String {
        token(value)
    }
}
