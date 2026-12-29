# Exercise Intelligence

A small Swift library extracted from LEAPT for resolving exercise names and ranking potential alternatives using caller-supplied exercise metadata. It runs locally, makes no network requests, and does not include an exercise catalogue, media, or health records.

This is an early, independently extracted package; LEAPT currently uses its own copy. APIs and scoring may change. It has not been clinically validated.

## Usage

Requires Swift 5.9 or newer. To test a checkout, run `swift test`. Add the repository as a Swift package in Xcode or in `Package.swift`; pin a specific revision until a versioned release is available.

```swift
import ExerciseIntelligence

let bench = CanonicalExerciseID("bench")!
let dumbbell = CanonicalExerciseID("dumbbell-press")!
let catalogue = ExerciseIdentityCatalog(entries: [
    .init(id: bench, displayName: "Bench press", aliases: ["flat bench"]),
    .init(id: dumbbell, displayName: "Dumbbell press")
])
let profiles = [
    ExerciseIntelligenceProfile(exerciseID: bench, equipment: "barbell",
        movementPatterns: ["horizontal push"],
        primaryMuscles: [.init(muscleID: "chest", weight: 1)]),
    ExerciseIntelligenceProfile(exerciseID: dumbbell, equipment: "dumbbell",
        movementPatterns: ["horizontal push"],
        primaryMuscles: [.init(muscleID: "chest", weight: 1)])
]
let engine = ExerciseIntelligenceEngine(catalogue: catalogue, profiles: profiles)
let match = engine.resolveIdentity("flat bench")
let alternatives = engine.rankedAlternatives(
    for: bench, constraints: .init(availableEquipment: ["dumbbell"])
)
```

The sample metadata is illustrative. Check `match.kind` for resolved, ambiguous, and unresolved inputs. Each alternative includes scoring components, a compromise description, an estimated-low confidence label, and a flag requiring independent load calibration.

## Scope and limitations

- The caller supplies and validates exercise identities, aliases, muscles, equipment and all other metadata.
- Rankings are deterministic heuristics, not proof that an exercise is safe, equivalent, effective or appropriate for an individual. This software does not provide medical advice.
- The substitution engine filters excluded exercise IDs, available equipment and excluded movement patterns. Other fields on the shared `TrainingConstraintSet`, such as scheduling and locked sessions, relate to training-plan validation and are not substitution filters. `availableMinutes` in `ExerciseSubstitutionContext` affects ranking; a nonpositive value rejects candidates.
- Assess pain, injury, individual needs and exercise suitability separately; never transfer prescribed loads without recalibration.
- The test suite has passed on macOS and in the Linux CI job. Production deployments and clinical suitability have not been validated.

## Contributing

Issues and substantive pull requests are welcome. Include a reproducible example and tests for behavior changes. Do not submit health records, credentials or proprietary exercise media.

## Licence

MIT; see [LICENSE](LICENSE). The repository does not include or license LEAPT branding, user data, or its exercise catalogue and media.
