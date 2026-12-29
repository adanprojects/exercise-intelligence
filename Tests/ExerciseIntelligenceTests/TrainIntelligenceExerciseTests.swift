import Foundation
import XCTest

@testable import ExerciseIntelligence

final class TrainIntelligenceExerciseTests: XCTestCase {
    private let bench = CanonicalExerciseID("barbell-bench-press")!
    private let dumbbellPress = CanonicalExerciseID("dumbbell-bench-press")!
    private let machinePress = CanonicalExerciseID("machine-chest-press")!
    private let overheadPress = CanonicalExerciseID("barbell-overhead-press")!

    func testIdentityResolvesExactAliasAndPreservesAmbiguityAndUnresolvedInput() {
        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press", aliases: ["flat bench"]),
            CanonicalExerciseIdentity(id: dumbbellPress, displayName: "Dumbbell Bench Press", aliases: ["flat bench"])
        ])
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [])

        XCTAssertEqual(engine.resolveIdentity("BARBELL-bench_press").canonicalID, bench)
        XCTAssertEqual(engine.resolveIdentity("flat bench").kind, .ambiguous)
        XCTAssertEqual(engine.resolveIdentity("flat bench").candidates, [bench, dumbbellPress])
        XCTAssertEqual(engine.resolveIdentity("unlisted movement").kind, .unresolved)
    }

    func testIdentityDeduplicatesRepeatedAliasesAndRejectsBlankInput() {
        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(
                id: bench,
                displayName: "Barbell Bench Press",
                aliases: ["Flat Bench", "flat-bench", "BARBELL bench press"]
            ),
            CanonicalExerciseIdentity(id: dumbbellPress, displayName: "Dumbbell Bench Press")
        ])
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [])

        XCTAssertEqual(engine.resolveIdentity("  FLAT__BENCH ").canonicalID, bench)
        XCTAssertEqual(engine.resolveIdentity("   ").kind, .unresolved)
        XCTAssertEqual(engine.resolveIdentity("\n\t").candidates, [])
    }

    func testNormalizesEquipmentAndMovementConstraintsBeforeFiltering() {
        let engine = makeEngine()
        let constraints = TrainingConstraintSet(
            excludedExerciseIDs: [machinePress],
            availableEquipment: ["DUMBBELLS"],
            excludedMovementPatterns: ["horizontal-push"]
        )

        let candidates = engine.alternatives(for: bench, constraints: constraints)
        XCTAssertTrue(candidates.isEmpty)
    }

    func testRanksDeterministicallyAndUsesStableIDTieBreak() {
        let engine = makeEngine()
        let context = ExerciseSubstitutionContext(
            goal: .hypertrophy,
            requestedRepRange: TrainingRepRange(minimum: 8, maximum: 12)
        )

        let first = engine.alternatives(for: bench, constraints: TrainingConstraintSet(), context: context)
        let second = engine.alternatives(for: bench, constraints: TrainingConstraintSet(), context: context)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.map(\.replacementExerciseID.rawValue), [machinePress.rawValue, dumbbellPress.rawValue, overheadPress.rawValue])
        XCTAssertTrue(zip(first, first.dropFirst()).allSatisfy { $0.equivalenceScore >= $1.equivalenceScore })
    }

    func testFiltersUnavailableEquipmentExcludedExerciseAndMovementWithoutUnsafeFallback() {
        let engine = makeEngine()
        let constraints = TrainingConstraintSet(
            excludedExerciseIDs: [dumbbellPress],
            availableEquipment: ["machine"],
            excludedMovementPatterns: ["vertical push"]
        )

        let candidates = engine.alternatives(for: bench, constraints: constraints)
        XCTAssertEqual(candidates.map(\.replacementExerciseID), [machinePress])
        XCTAssertFalse(candidates.contains { $0.replacementExerciseID == dumbbellPress })
        XCTAssertFalse(candidates.contains { $0.replacementExerciseID == overheadPress })
    }

    func testPreservesPrimaryAndSecondaryContributionsAndRequiresIndependentCalibration() {
        let engine = makeEngine()
        XCTAssertEqual(engine.muscleContributions(for: bench), [
            MuscleContribution(muscleID: "chest", weight: 1),
            MuscleContribution(muscleID: "triceps", weight: 0.4)
        ])

        let candidate = try! XCTUnwrap(engine.alternatives(for: bench, constraints: TrainingConstraintSet()).first)
        XCTAssertTrue(candidate.requiresIndependentLoadCalibration)
        XCTAssertTrue(candidate.compromise.localizedCaseInsensitiveContains("calibrate"))
        XCTAssertEqual(candidate.confidence, .estimatedLowConfidence)
    }

    func testMuscleContributionsNormalizeRolesWithoutInventingZeroOrInvalidLoads() {
        let profile = ExerciseIntelligenceProfile(
            exerciseID: bench,
            equipment: "barbell",
            movementPatterns: ["horizontal push"],
            primaryMuscles: [
                MuscleContribution(muscleID: " Chest ", weight: 0.7),
                MuscleContribution(muscleID: "", weight: 99),
                MuscleContribution(muscleID: "shoulders", weight: .nan)
            ],
            secondaryMuscles: [
                MuscleContribution(muscleID: "chest", weight: 0.3),
                MuscleContribution(muscleID: "triceps", weight: 0)
            ]
        )

        XCTAssertEqual(profile.allMuscleContributions, [
            MuscleContribution(muscleID: "chest", weight: 1)
        ])
    }

    func testContextChangesGoalRepTimeFatigueAndPreferenceScoringWithoutChangingEligibility() {
        let engine = makeEngine()
        let context = ExerciseSubstitutionContext(
            goal: .strength,
            requestedRepRange: TrainingRepRange(minimum: 3, maximum: 5),
            availableMinutes: 2,
            fatigueBudget: 0.1,
            preferredEquipment: ["machine"]
        )

        let candidates = engine.alternatives(for: bench, constraints: TrainingConstraintSet(), context: context)
        XCTAssertEqual(candidates.count, 3)
        XCTAssertEqual(candidates.first?.replacementExerciseID, machinePress)
        XCTAssertLessThan(candidates.first?.components.fatigueAndTimeCompatibility ?? 1, 1)
        XCTAssertEqual(candidates.first?.components.userPreference, 1)
    }

    func testMissingProfileNeverInventsAnEquivalence() {
        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press"),
            CanonicalExerciseIdentity(id: dumbbellPress, displayName: "Dumbbell Bench Press")
        ])
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [])
        XCTAssertTrue(engine.alternatives(for: bench, constraints: TrainingConstraintSet()).isEmpty)
    }

    func testConflictingDuplicateProfilesAreUnavailableRatherThanArbitrarilySelected() {
        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press"),
            CanonicalExerciseIdentity(id: dumbbellPress, displayName: "Dumbbell Bench Press")
        ])
        let first = makeProfile(id: bench, equipment: "barbell", muscles: ["chest"])
        let conflicting = makeProfile(id: bench, equipment: "machine", muscles: ["shoulders"])
        let candidate = makeProfile(id: dumbbellPress, equipment: "dumbbell", muscles: ["chest"])
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [first, conflicting, candidate])

        XCTAssertNil(engine.profile(for: bench))
        XCTAssertTrue(engine.alternatives(for: bench, constraints: TrainingConstraintSet()).isEmpty)
    }

    func testUnknownEquipmentConstraintCannotSilentlyBecomeAnyEquipment() {
        let engine = makeEngine()
        let constraints = TrainingConstraintSet(availableEquipment: ["teleporter"])

        XCTAssertTrue(engine.alternatives(for: bench, constraints: constraints).isEmpty)
    }

    func testImpossibleTimeAndUnsafeProfileDataDoNotProduceFallbackCandidates() {
        let engine = makeEngine()
        let noTime = ExerciseSubstitutionContext(availableMinutes: 0)
        XCTAssertTrue(engine.alternatives(for: bench, constraints: TrainingConstraintSet(), context: noTime).isEmpty)

        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press"),
            CanonicalExerciseIdentity(id: dumbbellPress, displayName: "Dumbbell Bench Press")
        ])
        let unusableSource = makeProfile(id: bench, equipment: "barbell", muscles: [], estimatedMinutes: 5)
        let validCandidate = makeProfile(id: dumbbellPress, equipment: "dumbbell", muscles: ["chest"])
        let unsafeEngine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [unusableSource, validCandidate])

        XCTAssertTrue(unsafeEngine.alternatives(for: bench, constraints: TrainingConstraintSet()).isEmpty)
    }

    func testEqualScoresUseCanonicalIDAsTheFinalTieBreak() {
        let alpha = CanonicalExerciseID("alpha-press")!
        let zulu = CanonicalExerciseID("zulu-press")!
        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press"),
            CanonicalExerciseIdentity(id: zulu, displayName: "Zulu Press"),
            CanonicalExerciseIdentity(id: alpha, displayName: "Alpha Press")
        ])
        let source = makeProfile(id: bench, equipment: "barbell", muscles: ["chest"])
        let identical = [
            makeProfile(id: zulu, equipment: "machine", muscles: ["chest"]),
            makeProfile(id: alpha, equipment: "machine", muscles: ["chest"])
        ]
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [source] + identical)

        XCTAssertEqual(
            engine.alternatives(for: bench, constraints: TrainingConstraintSet()).map(\.replacementExerciseID),
            [alpha, zulu]
        )
    }

    func testMuscleContributionsRequireAUniqueCataloguedIdentity() {
        let external = CanonicalExerciseID("external-press")!
        let duplicate = makeProfile(id: bench, equipment: "barbell", muscles: ["chest"])
        let engine = ExerciseIntelligenceEngine(
            catalogue: ExerciseIdentityCatalog(entries: [
                CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press"),
                CanonicalExerciseIdentity(id: dumbbellPress, displayName: "Dumbbell Bench Press")
            ]),
            profiles: [
                duplicate,
                makeProfile(id: bench, equipment: "machine", muscles: ["shoulders"]),
                makeProfile(id: external, equipment: "machine", muscles: ["chest"]),
                makeProfile(id: dumbbellPress, equipment: "dumbbell", muscles: ["chest"])
            ]
        )

        XCTAssertEqual(engine.muscleContributions(for: bench), [])
        XCTAssertEqual(engine.muscleContributions(for: external), [])
        XCTAssertEqual(engine.muscleContributions(for: dumbbellPress), [MuscleContribution(muscleID: "chest", weight: 1)])
        XCTAssertEqual(engine.muscleContributions(for: CanonicalExerciseID("missing-press")!), [])
    }

    func testBlankMovementMetadataDoesNotChangePatternSimilarity() {
        let candidate = CanonicalExerciseID("candidate-press")!
        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press"),
            CanonicalExerciseIdentity(id: candidate, displayName: "Candidate Press")
        ])
        let source = makeProfile(id: bench, equipment: "barbell", muscles: ["chest"])
        let equivalent = ExerciseIntelligenceProfile(
            exerciseID: candidate,
            equipment: "machine",
            movementPatterns: ["", "horizontal-push", "   "],
            primaryMuscles: [MuscleContribution(muscleID: "chest", weight: 1)],
            supportedGoals: [.strength],
            repRange: TrainingRepRange(minimum: 5, maximum: 10)
        )
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [source, equivalent])

        XCTAssertEqual(engine.alternatives(for: bench, constraints: TrainingConstraintSet()).first?.components.movementPatternOverlap, 1)
    }

    func testAnyEquipmentConstraintDoesNotPartiallyRestrictCandidates() {
        let engine = makeEngine()
        let candidates = engine.alternatives(
            for: bench,
            constraints: TrainingConstraintSet(availableEquipment: ["any", "machine"])
        )

        XCTAssertEqual(Set(candidates.map(\.replacementExerciseID)), Set([dumbbellPress, machinePress, overheadPress]))
    }

    private func makeEngine() -> ExerciseIntelligenceEngine {
        let catalogue = ExerciseIdentityCatalog(entries: [
            CanonicalExerciseIdentity(id: bench, displayName: "Barbell Bench Press"),
            CanonicalExerciseIdentity(id: dumbbellPress, displayName: "Dumbbell Bench Press"),
            CanonicalExerciseIdentity(id: machinePress, displayName: "Machine Chest Press"),
            CanonicalExerciseIdentity(id: overheadPress, displayName: "Barbell Overhead Press")
        ])
        let chest = [MuscleContribution(muscleID: "chest", weight: 1)]
        return ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [
            ExerciseIntelligenceProfile(
                exerciseID: bench,
                equipment: "barbell",
                movementPatterns: ["horizontal push"],
                primaryMuscles: chest,
                secondaryMuscles: [MuscleContribution(muscleID: "triceps", weight: 0.4)],
                supportedGoals: [.strength, .hypertrophy],
                repRange: TrainingRepRange(minimum: 5, maximum: 10),
                estimatedMinutes: 5,
                fatigueCost: 0.7,
                complexityCost: 0.2
            ),
            ExerciseIntelligenceProfile(
                exerciseID: dumbbellPress,
                equipment: "Dumbbells",
                movementPatterns: ["horizontal_push"],
                primaryMuscles: chest,
                secondaryMuscles: [MuscleContribution(muscleID: "triceps", weight: 0.4)],
                supportedGoals: [.strength, .hypertrophy],
                repRange: TrainingRepRange(minimum: 8, maximum: 12),
                estimatedMinutes: 5,
                fatigueCost: 0.6,
                complexityCost: 0.2
            ),
            ExerciseIntelligenceProfile(
                exerciseID: machinePress,
                equipment: "machine",
                movementPatterns: ["horizontal push"],
                primaryMuscles: chest,
                secondaryMuscles: [MuscleContribution(muscleID: "triceps", weight: 0.35)],
                supportedGoals: [.hypertrophy],
                repRange: TrainingRepRange(minimum: 8, maximum: 15),
                estimatedMinutes: 3,
                fatigueCost: 0.4,
                complexityCost: 0.1
            ),
            ExerciseIntelligenceProfile(
                exerciseID: overheadPress,
                equipment: "barbell",
                movementPatterns: ["vertical push"],
                primaryMuscles: [MuscleContribution(muscleID: "shoulders", weight: 1)],
                supportedGoals: [.strength, .hypertrophy],
                repRange: TrainingRepRange(minimum: 5, maximum: 10),
                estimatedMinutes: 5,
                fatigueCost: 0.7,
                complexityCost: 0.3
            )
        ])
    }

    private func makeProfile(
        id: CanonicalExerciseID,
        equipment: String,
        muscles: [String],
        estimatedMinutes: Int = 5
    ) -> ExerciseIntelligenceProfile {
        ExerciseIntelligenceProfile(
            exerciseID: id,
            equipment: equipment,
            movementPatterns: ["horizontal push"],
            primaryMuscles: muscles.map { MuscleContribution(muscleID: $0, weight: 1) },
            supportedGoals: [.strength, .hypertrophy],
            repRange: TrainingRepRange(minimum: 5, maximum: 10),
            estimatedMinutes: estimatedMinutes,
            fatigueCost: 0.5,
            complexityCost: 0.2
        )
    }
}
