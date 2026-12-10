## ADDED Requirements

### Requirement: Rotate bounded Kotlin build-channel descriptor probes

The assessor SHALL use the normal scoped assessment history to select up
to three current listed Kotlin build-channel leads per run while preserving
fresh acquisitions and existing provider budgets.

#### Scenario: History is usable

- **WHEN** a scoped snapshot has a valid last attempted descriptor version
- **THEN** the assessor starts at the next lower listed version and wraps to
  the newest when needed, even if the previous version is no longer listed

#### Scenario: History is unavailable

- **WHEN** history is missing, invalid, expired or out of scope
- **THEN** the assessor selects the newest listed leads first and exports
  the current scheduling outcome

#### Scenario: A batch is interrupted or has incomplete inputs

- **WHEN** a listing scope is incomplete or a provider preflight limit prevents
  a descriptor request
- **THEN** the assessor retains listing and probe failures and advances no
  further than the eligible prefix actually attempted with complete listings

#### Scenario: A lead is scheduled or deferred

- **WHEN** a version is selected, deferred or referenced by the cursor
- **THEN** the packet preserves the canonical blockers and applies its
  evidence checks only to current acquisitions
