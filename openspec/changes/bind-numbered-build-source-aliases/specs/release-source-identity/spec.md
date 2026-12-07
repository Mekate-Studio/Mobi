## ADDED Requirements

### Requirement: Numbered build source correspondence

For corroborated Kotlin build-name leads, the assessor SHALL record source
correspondence only when complete bounded publication pages identify an exact
canonical version and the numbered build tag and valid published tag advertise
the same peeled-or-direct target. The build grammar MUST be bounded. Conflicting
canonical identities, unresolved publication targets and missing evidence MUST
remain blocked.

#### Scenario: Both spelling and source corroborate

- **WHEN** a recognized numbered build tag matches the exact canonical version and shares the valid published tag's advertised target
- **THEN** the report records the publication, source and inventory digests with bounded examples and disjoint tag accounting

#### Scenario: Ambiguous or incomplete evidence

- **WHEN** the spelling disagrees, the targets differ, a competing version or unresolved publication shares the target, or publication coverage is incomplete
- **THEN** the build lead remains blocked and receives no source correspondence

### Requirement: Source correspondence has bounded authority

The assessor SHALL retain full model and membership digests with at most four
examples. Build aliases MUST remain outside canonical release lists and candidate
and interval selection. The step MUST reuse captured inputs and existing limits.

#### Scenario: Source correspondence at a qualifying release

- **WHEN** a build alias corresponds to an existing publication
- **THEN** the canonical release retains its existing independent commit and eligibility checks
- **AND** the build alias receives no publication date, notes, artifact equivalence or adoption authority
