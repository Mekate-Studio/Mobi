## ADDED Requirements

### Requirement: Bounded Toolchain development build revision observation

The assessor SHALL use an exact official build-info source artifact for a
supported Maven-only development version. A successful observation MUST match
the exact version and corroborate an immutable revision through the official
repository. It MUST NOT grant canonical publication, artifact equivalence or
candidate eligibility.

#### Scenario: An exact generated revision is corroborated

- **WHEN** the bounded archive contains one expected source member with the exact version and immutable revision and the official commit resolver agrees
- **THEN** the assessor records a companion source observation and preserves canonical publication blockers

#### Scenario: Scope and resource limits govern delivery

- **WHEN** an exact artifact request receives its expected signed HTTPS redirect
- **THEN** at most one matching delivery hop consumes the shared request and byte budgets
- **AND** the signed query is omitted from logs, arguments and receipts

#### Scenario: Missing, changed or malformed evidence

- **WHEN** the archive, version, redirect destination or resolved revision fails validation
- **THEN** recovery remains incomplete and the original blockers stay visible
