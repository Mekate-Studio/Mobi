## Purpose

Distinguish observed selected-component byte bindings from archive claims while preserving exact scope, ambiguity and missing coverage.

## ADDED Requirements

### Requirement: Selection evidence preserves byte and producer identity

The assessment SHALL bind captured archives and compiler-plugin bytes to validated selected artifact records only by SHA-256 and byte size. Results MUST retain configuration, variant and producer identities.

#### Scenario: Arbitrary archive name matches a selected component

- **WHEN** an archive has the exact identity of a selected Maven artifact
- **THEN** its scoped owner binding is reported independently of its filename and embedded metadata

### Requirement: Ambiguity and conflicting claims remain incomplete

The assessment MUST preserve multiple component owners, unsupported inputs, missing selection and embedded-claim disagreement as explicit incomplete results. Opaque component IDs and matching filenames MUST NOT become Maven identities.

#### Scenario: Equal bytes have distinct selected components

- **WHEN** two selected Maven components have the same byte identity
- **THEN** the result retains both components and reports ambiguous ownership

### Requirement: Attribution is bounded and does not authorize adoption

The assessment SHALL bound interpretation and fail incomplete when limits are exceeded. Observed bindings MUST NOT establish complete classpaths, shaded-content ownership, runtime service consumption, published origin or adoption authorization.

#### Scenario: A partial selected graph contains an exact match

- **WHEN** selected records match an archive while other inputs remain unassigned
- **THEN** scoped coverage is reported and broader provenance gates remain incomplete
