## ADDED Requirements

### Requirement: Corroborate one published Swift exporter dev artifact per assessment

The assessor SHALL compare at most one exact listed dev
`swift-export-embeddable` JAR with the corresponding archive member for a
corroborated public Kotlin CI checkout in the current descriptor window.

#### Scenario: The exact content agrees

- **WHEN** the archive metadata has the expected path, name and size and the
  complete CI and registry downloads agree on size and SHA-256
- **THEN** the packet records the exact coordinate, build, revision, listing
  digest and both content receipts

#### Scenario: A route or result exceeds its scope

- **WHEN** a request exceeds the provider limit or the result is missing,
  oversized, truncated or inconsistent
- **THEN** the assessor withholds the exporter binding and preserves any
  independently verified source and utility evidence

#### Scenario: A larger response is needed

- **WHEN** the assessor requests the exact exporter JAR over the supported
  read-only archive member or dev registry route
- **THEN** it may use at most 12 MiB per copy within the existing aggregate
  provider limits, including the checked registry delivery hop
