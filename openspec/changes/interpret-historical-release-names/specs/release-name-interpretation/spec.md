# Spec Delta

## Purpose

Make historical release-name interpretation reviewable through official publication evidence while preserving uncertainty about current or newer identities.

## ADDED Requirements

### Requirement: Corroborated historical naming evidence
The assessment SHALL bind historical naming classifications to the selected repository, baseline numeric core, official publication records and interpreter identity. Missing, contradictory or insufficient corroboration SHALL retain incomplete coverage. Existing acquisition and record bounds SHALL apply.

#### Scenario: Corroborated older naming family
- **WHEN** independent official tag/title records corroborate a supported naming family and its numeric core is strictly older than baseline
- **THEN** interpretation records historical naming evidence and counts without inferring publication age or compatibility

#### Scenario: Ambiguous metadata
- **WHEN** tag/title identities conflict, records are duplicated inconsistently or proof is missing
- **THEN** the affected names remain unresolved

### Requirement: Unbound leads remain blocked
Inferred same-core or newer build names SHALL remain a blocked coverage group bound to the complete raw inventory. Grouping SHALL NOT establish full per-version assessment or grant dates, notes, canonical commit identity, adoption or retirement. Unknown names SHALL remain explicit gaps.

#### Scenario: Build lead overlaps a published version
- **WHEN** an inferred build name resembles a version with an official release
- **THEN** it receives no publication or source authority from that different tag and remains blocked

#### Scenario: Complete accounting
- **WHEN** tag acquisition completes
- **THEN** every tag belongs to historical, newer canonical, unknown or blocked inferred-lead accounting, with complete raw membership retained as ignored evidence
