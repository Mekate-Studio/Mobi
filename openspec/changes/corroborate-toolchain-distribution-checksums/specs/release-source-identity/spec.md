## ADDED Requirements

### Requirement: Declared Toolchain distribution checksum

After resolving a dev companion revision, the assessor SHALL inspect at most
one exact distribution lead per assessment. It MUST require the same exact
version and SHA-256 in both official wrappers and the exact registry sidecar
to record agreed checksum declarations. It MUST preserve publication and
verified archive-byte gaps.

#### Scenario: All three exact declarations agree

- **WHEN** both wrappers declare the exact version and agree with the exact registry SHA-256 sidecar
- **THEN** the assessor retains the archive URL, expected digest and digest-bound evidence for that version and companion claim

#### Scenario: Evidence is missing or disagrees

- **WHEN** any required declaration is absent, invalid or disagrees
- **THEN** the assessor reports an incomplete observation and preserves the previous blockers

#### Scenario: Exact delivery scope is preserved

- **WHEN** an exact official wrapper follows its permitted redirect
- **THEN** the assessor charges both requests and retains the original registry URL and query-free redirect evidence
