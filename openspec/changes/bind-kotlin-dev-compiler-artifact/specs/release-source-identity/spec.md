## ADDED Requirements

### Requirement: Corroborate the prioritized Kotlin dev compiler artifact

The assessor SHALL compare at most one exact listed dev
`kotlin-compiler-embeddable` JAR against the corresponding TeamCity archive
member for the priority checkout after its two companion byte checks succeed.

#### Scenario: The exact content agrees

- **WHEN** the archive metadata is exact and the complete named CI and dev
  registry JARs agree on size and SHA-256
- **THEN** the packet records the version, coordinate, checkout and content
  receipts and the verifier can reproduce the proof offline

#### Scenario: The priority checkout or artifact is unproven

- **WHEN** a prerequisite, path, limit, receipt or byte comparison fails
- **THEN** the compiler proof remains incomplete and the other artifact
  results stay available

#### Scenario: A larger response is needed

- **WHEN** the configured provider reads the exact compiler JAR content
- **THEN** it uses at most 56 MiB and twenty seconds per copy within the
  existing aggregate provider budgets
