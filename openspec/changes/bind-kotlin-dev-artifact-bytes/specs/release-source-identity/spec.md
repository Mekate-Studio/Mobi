## ADDED Requirements

### Requirement: Compare an exact Kotlin dev JAR with the CI artifact

The assessor SHALL compare the exact `kotlin-native-utils` channel artifact
with the same named member of the corroborated build's Maven archive within
the existing provider limits.

#### Scenario: The exact artifact bytes agree

- **WHEN** the complete member and registry JAR agree on size and SHA-256
- **THEN** the packet binds that coordinate to the captured checkout and
  preserves the two input receipts

#### Scenario: Artifact identity remains incomplete

- **WHEN** the build, listing, exact member, size or digest is unavailable,
  unsupported or inconsistent
- **THEN** the packet preserves the applicable incomplete result and all
  independently verified checkout and publication evidence
