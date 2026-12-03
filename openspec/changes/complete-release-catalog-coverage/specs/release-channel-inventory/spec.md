# Spec Delta

## Purpose

Make official release-channel inventory coverage explicit without inventing publication evidence or hiding unsupported tag identities.

## ADDED Requirements

### Requirement: Bounded complete tag inventory
The assessment SHALL retain digest-bound official tag evidence within shared request, byte and deadline budgets. Truncation, transport failure, malformed identities and exceeded ref limits SHALL remain incomplete. Temporary transport storage SHALL be cleaned before qualification.

#### Scenario: Repository exceeds former pagination limit
- **WHEN** more than four hundred official tags fit the transport bounds
- **THEN** all advertised tags are considered without assuming version or publication ordering

#### Scenario: Incomplete acquisition
- **WHEN** acquisition fails or exceeds a bound
- **THEN** no complete tag inventory is credited and no alternate provider is silently used

### Requirement: Conservative interval interpretation
Recognized versions at or below baseline SHALL be excluded before interval publication validation. Stable and prerelease versions above baseline SHALL retain existing publication evidence requirements. Unknown tag names SHALL remain explicit gaps with counts and raw digest evidence.

#### Scenario: Historical date is malformed
- **WHEN** a recognized historical release lacks a valid publication date
- **THEN** it does not invalidate newer interval records

#### Scenario: Unreadable newer publication or tag
- **WHEN** newer publication metadata or an advertised tag name cannot be interpreted
- **THEN** assessment remains incomplete rather than reporting no updates or inferring adoption readiness
