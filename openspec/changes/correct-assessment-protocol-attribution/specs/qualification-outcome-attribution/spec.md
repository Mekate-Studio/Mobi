## Purpose

Keep automated qualification outcomes attributable to command evidence so infrastructure uncertainty cannot become an unsupported dependency regression or approval.

## ADDED Requirements

### Requirement: Explicit semantic failure diagnostics

The qualifier SHALL distinguish explicit compiler and test failures from dependency inventory text. An unexplained nonzero exit MUST remain infrastructure/inconclusive; compiler scopes or artifact names alone MUST NOT establish semantic regression.

#### Scenario: Dependency inventory with an unrelated cache failure

- **WHEN** a nonzero command prints COMPILE scope, an error-prone artifact path and a missing cache exception without an explicit compiler/test failure
- **THEN** its outcome is infrastructure
- **AND** candidate qualification remains inconclusive and cannot recommend adoption or reject the dependency as regressed

#### Scenario: Actual compiler or test failure

- **WHEN** a command supplies supported explicit compiler diagnostics or test-failure markers
- **THEN** it retains failed classification
- **AND** existing network, missing-prerequisite and unsupported-target rules remain in force

### Requirement: Classification evidence remains reviewable

Each completed classified command SHALL retain its classification with the original exit status, duration and log digest. Historical packets MUST remain immutable; replayed diagnostics MUST NOT renew native qualification, provider freshness or approval.

#### Scenario: Retained log reclassification

- **WHEN** a prior log is verified by its original digest and interpreted by corrected code
- **THEN** the new classification is separate replay evidence
- **AND** the original result, timestamps and approval state remain unchanged
