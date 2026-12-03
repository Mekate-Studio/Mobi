## Purpose

Tie automated release assessments to captured official publication and source identities so a mutable or ambiguous name cannot silently change the code assessed.

## ADDED Requirements

### Requirement: Captured release source binding

The assessor SHALL bind the baseline and each canonical release to its exact official advertised tag, repository and inventory digest. Missing tags, inconsistent publication identities and conflicting source aliases MUST remain incomplete. Naming inference alone MUST NOT grant source authority.

#### Scenario: Consistent annotated and lightweight tags

- **WHEN** a canonical release's exact tag is advertised and its bounded version aliases agree on the referenced object
- **THEN** the report retains the original object, optional peeled identity and complete inventory digest as advertised evidence
- **AND** independent commit validation is still required

#### Scenario: Missing or ambiguous source

- **WHEN** the exact published tag is absent, publication identities conflict, aliases disagree or the alias bound is exceeded
- **THEN** the affected binding is incomplete and cannot produce a complete upstream assessment
- **AND** unresolved raw membership remains bound to retained evidence

### Requirement: Verified immutable source endpoints

Before collecting a release interval, the assessor SHALL independently resolve explicit tag references and require both commits to match the same captured inventory. Missing, changed or cross-bound evidence MUST refuse interval collection. API comparison endpoints and exact Git fallback MUST use those verified commits.

#### Scenario: Tag movement or branch ambiguity

- **WHEN** a tag resolves to a commit different from its advertised object or peeled identity
- **THEN** interval collection stops before comparison or Git fallback
- **AND** the report records the source identity mismatch without substituting a branch

#### Scenario: Verified interval fallback

- **WHEN** both commits match their advertisement but comparison contents are incomplete or endpoint identities disagree
- **THEN** the existing bounded exact Git fallback uses the verified immutable endpoints
- **AND** the report retains their identity proof through success or failure

### Requirement: Bounded assessment and independent decisions

Source binding SHALL reuse existing release pages, tag advertisements and commit acquisitions within existing request, byte and execution limits. It MUST NOT infer publication dates, artifact equivalence, adoption approval or workaround retirement.

#### Scenario: Unbound build publication leads

- **WHEN** inferred same/newer build names lack canonical publication identity
- **THEN** their existing blocked coverage remains explicit
- **AND** no source-name match grants eligibility or closes the automation prerequisite
