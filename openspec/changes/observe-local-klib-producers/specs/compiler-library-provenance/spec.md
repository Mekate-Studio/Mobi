## ADDED Requirements

### Requirement: Observe local producers of selected task KLibs

Assessment SHALL bind a selected private task KLib to one observed Kotlin/Native
library output when the trace, target, exact output path, consumer ordering and
post-build fingerprint agree. The observation SHALL retain the
invocation-time byte uncertainty.

#### Scenario: An observed producer spans the selected file's provenance

- **WHEN** a single library output precedes every observed consumer of its exact
  path in the same trace and target
- **THEN** the selected KLib records its local producer and file identity

#### Scenario: Selection is unprovable

- **WHEN** the trace, output, fingerprint, target or order is missing,
  ambiguous or contradictory
- **THEN** the assessor retains the unresolved input
