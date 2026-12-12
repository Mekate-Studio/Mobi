## ADDED Requirements

### Requirement: Scope Kotlin update coverage to official publications

The assessor SHALL use bounded official release and exact Maven evidence for
Kotlin published stable and prerelease coverage. It SHALL retain standalone
tag and dev listing observations as diagnostics and require exact published
source binding for release coverage.

#### Scenario: An advertised tag has no publication evidence

- **WHEN** a tag appears only in the Git inventory or development listings
- **THEN** the observation remains visible in diagnostic evidence and does
  not create an update candidate or block the published-release interval

#### Scenario: A published release has incomplete evidence

- **WHEN** an in-interval release is incomplete or a newer release may be
  eligible under the existing policy
- **THEN** the assessment reports a blocker for the selected update

#### Scenario: A newer release is below the age floor

- **WHEN** a verified publication after the selected update is too young
- **THEN** the selected interval can be assessed and the newer release
  retains its evidence gaps and defer decision
