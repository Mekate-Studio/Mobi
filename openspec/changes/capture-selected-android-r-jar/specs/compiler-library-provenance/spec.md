## ADDED Requirements

### Requirement: Observe the delegated producer of the selected Android resource JAR

The assessor SHALL match the selected Android debug resource JAR to its executed
delegated Gradle task using the exact path and SHA-256 with byte size. The
observation SHALL retain the invocation-time byte limitation.

#### Scenario: The declared output matches the selected resource JAR

- **WHEN** a single successful prepare build records the freshly executed task's
  bounded output and it matches the Android app compiler capture
- **THEN** the packet records local delegated task correspondence

#### Scenario: The task output cannot be established

- **WHEN** the task is skipped, unobserved, duplicated or its recorded output
  cannot be matched safely and exactly
- **THEN** the selected input remains unresolved
