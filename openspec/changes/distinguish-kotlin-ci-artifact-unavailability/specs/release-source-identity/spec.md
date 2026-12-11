## ADDED Requirements

### Requirement: Distinguish unavailable Kotlin CI member metadata

The assessor SHALL distinguish the observed empty TeamCity member response
from a conflicting member identity.

#### Scenario: The exact member metadata response is empty

- **WHEN** TeamCity returns the observed empty names for a requested member
- **THEN** the packet records unavailable member metadata and checks the exact
  enclosing archive metadata within the existing request and response bounds

#### Scenario: The archive metadata response arrives

- **WHEN** the archive metadata is available, empty or invalid
- **THEN** the packet records the result separately from the incomplete member
  binding and preserves independently verified checkout evidence

#### Scenario: The member response identifies a different path

- **WHEN** the member response conflicts with the expected name or path
- **THEN** the packet preserves the mismatch and withholds byte authority
