import XCTest
import ExerciseIntelligence

final class PublicAPITests: XCTestCase {
    func testConsumerCanResolveAliasAndFindAvailableAlternative() throws {
        let bench = try XCTUnwrap(CanonicalExerciseID("bench"))
        let press = try XCTUnwrap(CanonicalExerciseID("dumbbell-press"))
        let catalog = ExerciseIdentityCatalog(entries: [
            .init(id: bench, displayName: "Bench press", aliases: ["flat bench"]),
            .init(id: press, displayName: "Dumbbell press")
        ])
        let profiles = [
            ExerciseIntelligenceProfile(exerciseID: bench, equipment: "barbell", movementPatterns: ["horizontal push"], primaryMuscles: [.init(muscleID: "chest", weight: 1)]),
            ExerciseIntelligenceProfile(exerciseID: press, equipment: "dumbbell", movementPatterns: ["horizontal push"], primaryMuscles: [.init(muscleID: "chest", weight: 1)])
        ]
        let engine = ExerciseIntelligenceEngine(catalogue: catalog, profiles: profiles)
        XCTAssertEqual(engine.resolveIdentity("flat bench").canonicalID, bench)
        XCTAssertEqual(engine.rankedAlternatives(for: bench, constraints: .init(availableEquipment: ["dumbbell"])).count, 1)
    }

    func testExtremeMetadataDoesNotOverflowScoresOrCrash() throws {
        let source = try XCTUnwrap(CanonicalExerciseID("source"))
        let alternative = try XCTUnwrap(CanonicalExerciseID("alternative"))
        let catalogue = ExerciseIdentityCatalog(entries: [
            .init(id: source, displayName: "Source"),
            .init(id: alternative, displayName: "Alternative")
        ])
        let muscles: [MuscleContribution] = [
            .init(muscleID: "chest", weight: .greatestFiniteMagnitude),
            .init(muscleID: "triceps", weight: .greatestFiniteMagnitude)
        ]
        let profiles = [source, alternative].map {
            ExerciseIntelligenceProfile(exerciseID: $0, equipment: "machine",
                movementPatterns: ["push"], primaryMuscles: muscles,
                repRange: .init(minimum: 0, maximum: .max))
        }
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: profiles)
        let context = ExerciseSubstitutionContext(requestedRepRange: .init(minimum: 0, maximum: .max))
        let candidate = try XCTUnwrap(engine.rankedAlternatives(for: source, context: context).first)
        XCTAssertEqual(candidate.components.weightedMuscleSimilarity, 1)
        XCTAssertTrue(candidate.equivalenceScore.isFinite)
    }

    func testOverflowingDuplicateMuscleWeightsRejectProfile() throws {
        let source = try XCTUnwrap(CanonicalExerciseID("source"))
        let alternative = try XCTUnwrap(CanonicalExerciseID("alternative"))
        let catalogue = ExerciseIdentityCatalog(entries: [
            .init(id: source, displayName: "Source"),
            .init(id: alternative, displayName: "Alternative")
        ])
        let sourceProfile = ExerciseIntelligenceProfile(exerciseID: source, equipment: "machine",
            movementPatterns: ["push"], primaryMuscles: [
                .init(muscleID: "chest", weight: .greatestFiniteMagnitude),
                .init(muscleID: "chest", weight: .greatestFiniteMagnitude)
            ])
        let alternativeProfile = ExerciseIntelligenceProfile(exerciseID: alternative, equipment: "machine",
            movementPatterns: ["push"], primaryMuscles: [.init(muscleID: "chest", weight: 1)])
        let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: [sourceProfile, alternativeProfile])
        XCTAssertTrue(engine.rankedAlternatives(for: source).isEmpty)
    }
}
