import Foundation

public enum TrainIntelligenceContractVersion {
    public static let snapshot = "train-intelligence.snapshot.v1"
    public static let policy = TrainingPolicyVersion(identifier: "train-intelligence.policy.v1", exerciseCatalogueVersion: "catalogue.v1", deterministicSeed: "default")
}

public struct TrainingPolicyVersion: Codable, Equatable, Hashable, Sendable {
    public let identifier: String
    public let exerciseCatalogueVersion: String
    public let deterministicSeed: String
    public init(identifier: String, exerciseCatalogueVersion: String, deterministicSeed: String) { self.identifier = identifier; self.exerciseCatalogueVersion = exerciseCatalogueVersion; self.deterministicSeed = deterministicSeed }
}


public struct CanonicalExerciseID: Codable, Equatable, Hashable, Sendable {
    public let rawValue: String
    public init?(rawValue: String) { let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines); guard !value.isEmpty else { return nil }; self.rawValue = value }
    public init?(_ rawValue: String) { self.init(rawValue: rawValue) }
}

public enum TrainingGoal: String, Codable, CaseIterable, Sendable { case generalFitness, strength, hypertrophy, conditioning, userDefined }

public enum TrainingDataConfidence: String, Codable, CaseIterable, Sendable { case measuredWithProvenance, derivedHighConfidence, estimatedLowConfidence, unavailable }

public struct CanonicalExerciseIdentity: Codable, Equatable, Sendable {
    public let id: CanonicalExerciseID
    public let displayName: String
    public let aliases: [String]
    public init(id: CanonicalExerciseID, displayName: String, aliases: [String] = []) { self.id = id; self.displayName = displayName; self.aliases = aliases }
}
public enum ExerciseResolutionKind: String, Codable, Sendable { case resolved, ambiguous, unresolved }
public struct ExerciseResolution: Codable, Equatable, Sendable {
    public let input: String; public let kind: ExerciseResolutionKind; public let canonicalID: CanonicalExerciseID?; public let candidates: [CanonicalExerciseID]
    public init(input: String, kind: ExerciseResolutionKind, canonicalID: CanonicalExerciseID? = nil, candidates: [CanonicalExerciseID] = []) { self.input = input; self.kind = kind; self.canonicalID = canonicalID; self.candidates = candidates }
}
public struct ExerciseIdentityCatalog: Codable, Equatable, Sendable {
    public let entries: [CanonicalExerciseIdentity]
    public init(entries: [CanonicalExerciseIdentity]) { self.entries = entries.sorted { $0.id.rawValue < $1.id.rawValue } }
    public func resolve(_ label: String) -> ExerciseResolution {
        let normalized = Self.normalize(label)
        let matches = entries.filter { ([ $0.id.rawValue, $0.displayName ] + $0.aliases).map(Self.normalize).contains(normalized) }.map(\.id).sorted { $0.rawValue < $1.rawValue }
        if matches.count == 1 { return ExerciseResolution(input: label, kind: .resolved, canonicalID: matches[0]) }
        return matches.isEmpty ? ExerciseResolution(input: label, kind: .unresolved) : ExerciseResolution(input: label, kind: .ambiguous, candidates: matches)
    }
    private static func normalize(_ value: String) -> String { value.lowercased(with: Locale(identifier: "en_US_POSIX")).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }
}

public struct TrainingConstraintSet: Codable, Equatable, Sendable {
    public let excludedExerciseIDs: Set<CanonicalExerciseID>
    public let availableEquipment: Set<String>
    public let excludedLocalDateKeys: Set<String>
    public let maximumSessionMinutes: Int?
    public let minimumSessionMinutes: Int?
    public let excludedMovementPatterns: Set<String>
    public let lockedExerciseIDs: Set<CanonicalExerciseID>
    public let lockedSessionIDs: Set<String>
    public init(excludedExerciseIDs: Set<CanonicalExerciseID> = [], availableEquipment: Set<String> = [], excludedLocalDateKeys: Set<String> = [], maximumSessionMinutes: Int? = nil, minimumSessionMinutes: Int? = nil, excludedMovementPatterns: Set<String> = [], lockedExerciseIDs: Set<CanonicalExerciseID> = [], lockedSessionIDs: Set<String> = []) { self.excludedExerciseIDs = excludedExerciseIDs; self.availableEquipment = availableEquipment; self.excludedLocalDateKeys = excludedLocalDateKeys; self.maximumSessionMinutes = maximumSessionMinutes; self.minimumSessionMinutes = minimumSessionMinutes; self.excludedMovementPatterns = excludedMovementPatterns; self.lockedExerciseIDs = lockedExerciseIDs; self.lockedSessionIDs = lockedSessionIDs }
    public func violations(for plan: TrainingPlan) -> [TrainingConstraintViolation] {
        var result: [TrainingConstraintViolation] = []
        let planSessionIDs = Set(plan.sessions.map(\.id))
        for lockedSessionID in lockedSessionIDs.sorted() where !planSessionIDs.contains(lockedSessionID) {
            result.append(.init(
                code: "locked_session_missing",
                message: "A locked session is not present in the candidate plan.",
                sessionID: lockedSessionID
            ))
        }
        for session in plan.sessions {
            if excludedLocalDateKeys.contains(session.localDateKey) { result.append(.init(code: "excluded_date", message: "The session is scheduled on an excluded date.", sessionID: session.id)) }
            if let maximumSessionMinutes, session.estimatedDurationMinutes > maximumSessionMinutes { result.append(.init(code: "session_time_exceeded", message: "The session exceeds the maximum declared duration.", sessionID: session.id)) }
            if let minimumSessionMinutes, session.estimatedDurationMinutes < minimumSessionMinutes { result.append(.init(code: "session_time_below_minimum", message: "The session is below the minimum declared duration.", sessionID: session.id)) }
            for exercise in session.exercises {
                if exercise.plannedSets < 0 { result.append(.init(code: "invalid_set_count", message: "Planned sets cannot be negative.", sessionID: session.id, exerciseID: exercise.exerciseID)) }
                if let reps = exercise.repRange, reps.minimum > reps.maximum || reps.minimum < 0 { result.append(.init(code: "invalid_rep_range", message: "The repetition range is invalid.", sessionID: session.id, exerciseID: exercise.exerciseID)) }
                if excludedExerciseIDs.contains(exercise.exerciseID) { result.append(.init(code: "excluded_exercise", message: "The exercise is explicitly excluded.", sessionID: session.id, exerciseID: exercise.exerciseID)) }
                if !availableEquipment.isEmpty && !availableEquipment.contains(exercise.equipment) { result.append(.init(code: "equipment_unavailable", message: "Required equipment is not available.", sessionID: session.id, exerciseID: exercise.exerciseID)) }
                if !excludedMovementPatterns.isDisjoint(with: exercise.movementPatterns) { result.append(.init(code: "movement_pattern_excluded", message: "The movement pattern is excluded.", sessionID: session.id, exerciseID: exercise.exerciseID)) }
            }
        }
        return result
    }
}
public struct TrainingConstraintViolation: Codable, Equatable, Sendable {
    public let code: String; public let message: String; public let sessionID: String?; public let exerciseID: CanonicalExerciseID?
    public init(code: String, message: String, sessionID: String? = nil, exerciseID: CanonicalExerciseID? = nil) { self.code = code; self.message = message; self.sessionID = sessionID; self.exerciseID = exerciseID }
}

public struct TrainingRepRange: Codable, Equatable, Sendable { public let minimum: Int; public let maximum: Int; public init(minimum: Int, maximum: Int) { self.minimum = minimum; self.maximum = maximum } }
public struct PlannedExercisePrescription: Codable, Equatable, Sendable {
    public let exerciseID: CanonicalExerciseID; public let equipment: String; public let movementPatterns: [String]; public let plannedSets: Int; public let repRange: TrainingRepRange?; public let estimatedMinutes: Int
    public init(exerciseID: CanonicalExerciseID, equipment: String, movementPatterns: [String] = [], plannedSets: Int, repRange: TrainingRepRange? = nil, estimatedMinutes: Int = 1) { self.exerciseID = exerciseID; self.equipment = equipment; self.movementPatterns = movementPatterns; self.plannedSets = plannedSets; self.repRange = repRange; self.estimatedMinutes = estimatedMinutes }
}
public struct PlannedTrainingSession: Codable, Equatable, Sendable {
    public let id: String; public let localDateKey: String; public let estimatedDurationMinutes: Int; public let exercises: [PlannedExercisePrescription]
    public init(id: String, localDateKey: String, estimatedDurationMinutes: Int, exercises: [PlannedExercisePrescription]) { self.id = id; self.localDateKey = localDateKey; self.estimatedDurationMinutes = estimatedDurationMinutes; self.exercises = exercises }
}
public struct TrainingPlan: Codable, Equatable, Sendable {
    public let id: String; public let revisionID: String; public let policyVersion: TrainingPolicyVersion; public let sessions: [PlannedTrainingSession]
    public init(id: String, revisionID: String, policyVersion: TrainingPolicyVersion, sessions: [PlannedTrainingSession]) { self.id = id; self.revisionID = revisionID; self.policyVersion = policyVersion; self.sessions = sessions }
}


public struct MuscleContribution: Codable, Equatable, Sendable { public let muscleID: String; public let weight: Double; public init(muscleID: String, weight: Double) { self.muscleID = muscleID; self.weight = weight } }

public struct EquivalenceScoreComponents: Codable, Equatable, Sendable { public let movementPatternOverlap: Double; public let weightedMuscleSimilarity: Double; public let goalAndRepFit: Double; public let historicalContinuity: Double; public let userPreference: Double; public let fatigueAndTimeCompatibility: Double; public let noveltyOrComplexityCost: Double; public init(movementPatternOverlap: Double, weightedMuscleSimilarity: Double, goalAndRepFit: Double, historicalContinuity: Double, userPreference: Double, fatigueAndTimeCompatibility: Double, noveltyOrComplexityCost: Double) { self.movementPatternOverlap = movementPatternOverlap; self.weightedMuscleSimilarity = weightedMuscleSimilarity; self.goalAndRepFit = goalAndRepFit; self.historicalContinuity = historicalContinuity; self.userPreference = userPreference; self.fatigueAndTimeCompatibility = fatigueAndTimeCompatibility; self.noveltyOrComplexityCost = noveltyOrComplexityCost } }
public struct SubstitutionCandidate: Codable, Equatable, Sendable { public let replacementExerciseID: CanonicalExerciseID; public let equivalenceScore: Double; public let components: EquivalenceScoreComponents; public let confidence: TrainingDataConfidence; public let compromise: String; public let requiresIndependentLoadCalibration: Bool; public init(replacementExerciseID: CanonicalExerciseID, equivalenceScore: Double, components: EquivalenceScoreComponents, confidence: TrainingDataConfidence, compromise: String, requiresIndependentLoadCalibration: Bool) { self.replacementExerciseID = replacementExerciseID; self.equivalenceScore = equivalenceScore; self.components = components; self.confidence = confidence; self.compromise = compromise; self.requiresIndependentLoadCalibration = requiresIndependentLoadCalibration }; public var isEligible: Bool { equivalenceScore >= 0 && equivalenceScore <= 1 && requiresIndependentLoadCalibration } }

public protocol ExerciseEquivalencePolicy: Sendable { func alternatives(for original: CanonicalExerciseID, constraints: TrainingConstraintSet) -> [SubstitutionCandidate] }

