## ADDED Requirements

### Requirement: Coordinated Kotlin publication listings

The assessor SHALL check exact version membership for each required Kotlin
coordinate. A version listed by any coordinate SHALL be visible through normal
catalog processing. A qualification candidate MUST have exact positive listing
evidence for all required coordinates in addition to the existing release
identity requirements.

#### Scenario: An incomplete Kotlin tuple remains visible

- **WHEN** a coordinate lists a version and another is absent, unavailable or differs in case
- **THEN** the assessor records each outcome and keeps the candidate incomplete

### Requirement: Scoped coverage of unbound build leads

The assessor SHALL classify each unbound build lead by exact GitHub release tag
and Maven version listing evidence. It MUST distinguish positive listings, an
absence limited to complete checked sources, and unavailable coverage. It MUST
retain full membership digests and bounded examples without granting build tags
publication identity or qualification authority.

#### Scenario: Provider coverage is incomplete

- **WHEN** no listing matches a build lead and a required listing is missing, malformed or capped
- **THEN** the lead stays blocked and the assessor reports unavailable coverage instead of an absence

#### Scenario: Coverage is complete within the checked sources

- **WHEN** a build lead has no exact match in the complete captured sources
- **THEN** the assessor records a scoped absence and preserves the unbound build blocker
