# Spec Delta

## Purpose

Describe literal upstream review-policy structure without certifying policy validity, effective routing, runtime ownership or provenance.

## ADDED Requirements

### Requirement: Retain empty owner lists literally
The assessor SHALL retain bounded ownerless pattern records in complete ordered declarations and structural deltas, preserving duplicate occurrences and order. It MUST NOT assign exclusion, clearing or approval semantics to empty owner lists.

#### Scenario: An unchanged ownerless record surrounds a changed declaration
- **WHEN** verified complete endpoints contain an ownerless pattern and an owner-bearing rule changes
- **THEN** the complete ordered records and structural delta remain visible with the empty owner list retained literally

#### Scenario: Ownerless record changes
- **WHEN** an empty owner list is added, removed, duplicated, reordered or replaced by named owners
- **THEN** the structural change remains visible without an effective-owner claim

### Requirement: Explicit structural scope
Complete review-metadata interpretation SHALL identify its scope as structural declarations only, with policy validity not established and effective routing not evaluated. Metadata findings MUST preserve those limits and grant no API, runtime, provenance, approval or retirement credit.

#### Scenario: Structurally complete ownerless policy
- **WHEN** the bounded reader can retain every input record
- **THEN** structural completeness does not certify Space acceptance or establish how the ownerless record affects routing

### Requirement: Preserve input refusals
Malformed nonempty owners, unsupported patterns, unsafe or unverifiable endpoints and bound overflow MUST remain incomplete without partial structural credit.

#### Scenario: Empty quoted owner is not an empty owner list
- **WHEN** a record contains an empty quoted name or a malformed token
- **THEN** interpretation refuses rather than treating that token as a valid ownerless record
