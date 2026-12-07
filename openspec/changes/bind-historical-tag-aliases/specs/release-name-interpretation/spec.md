# Spec Delta

## Purpose

Interpret corroborated historical tag namespaces without granting inferred names canonical publication, candidate-source or compatibility authority.

## ADDED Requirements

### Requirement: Historical namespace target corroboration
The assessor SHALL classify a supported numeric namespace as historical only when it is strictly older than baseline major/minor, all recognized witnesses at the exact same advertised target agree on that namespace, and the repository/baseline/publication naming evidence is bound and sufficient. Annotated and peeled targets SHALL remain distinct evidence.

#### Scenario: Corroborated historical tag variant
- **WHEN** a supported old numeric tag variant and recognized version tags share the same advertised target under bound naming evidence
- **THEN** the inventory records historical namespace classification with target, witness and inventory digests

### Requirement: Preserve unresolved coverage
Current/newer namespaces, conflicting targets or namespaces, contradictory published records, unsupported names and missing/changed evidence MUST remain unresolved. An unresolved publication MUST veto inferred aliases at its advertised target. Historical classification MUST NOT promote aliases into candidate releases or supply publication dates, notes, canonical commits, adoption or retirement.

#### Scenario: New name shares an old target
- **WHEN** a same/newer namespace points at a recognized older target
- **THEN** the name remains blocked without borrowing historical classification

#### Scenario: Published metadata contradicts an inferred name
- **WHEN** a published record remains unresolved or witness namespaces conflict
- **THEN** target equality does not waive the contradiction

### Requirement: Bounded complete accounting
The rule SHALL reuse existing record/acquisition/time bounds without new provider requests. It SHALL retain compact classification counts, complete membership/witness hashes and bounded examples while preserving full raw evidence and exact tag accounting.

#### Scenario: Large historical alias group
- **WHEN** many variants share recognized historical targets
- **THEN** each tag is accounted once and compact evidence binds all classifications without committing raw inventories
