## ADDED Requirements

### Requirement: Bounded Toolchain catalog recovery

The assessor SHALL use only the declared Toolchain repository and exact
JetBrains Maven coordinate for a bounded recovery batch. It MUST retain each
attempt's evidence and the deferred count and MUST honor existing resource limits.

#### Scenario: An exact Toolchain publication can be recovered

- **WHEN** an available Maven version has an exact canonical advertised tag and the official exact-tag response supplies valid and unambiguous release metadata
- **THEN** the assessor may use the record only after the independently resolved tag agrees with the advertised object
- **AND** ordinary qualification and approval requirements remain in effect

#### Scenario: A Maven-only descriptor names immutable source

- **WHEN** the exact POM identity and declared official repository match and its explicit revision resolves as the same object
- **THEN** the assessor retains a verified descriptor source observation
- **AND** missing canonical release notes, date and tag remain blocked

#### Scenario: Provider, identity or budget evidence is incomplete

- **WHEN** evidence is missing, ambiguous, malformed, does not match or exceeds the batch limit
- **THEN** the assessor records an incomplete or deferred outcome and preserves the original catalog gaps
