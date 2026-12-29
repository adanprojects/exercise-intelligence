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
}
