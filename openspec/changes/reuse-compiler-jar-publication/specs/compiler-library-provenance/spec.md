## ADDED Requirements

### Requirement: Reuse an exact primary JAR publication for an archive claim

The assessment SHALL use the phase's receipt-bound primary JAR publication
to evaluate an exact archive claim without another provider request.
Only unresolved archive claims consume the existing follow-up request allowance.

#### Scenario: An exact source is available during publication backlog

- **WHEN** an archive claim has exact publisher evidence from the compiler
  library stage and routine publication verification is still pending
- **THEN** the archive claim is compared using that receipt
- **AND** remaining archive acquisition is deferred

#### Scenario: The exact source is absent or invalid

- **WHEN** no unambiguous receipt-bound primary JAR publication is available
- **THEN** the claim follows bounded acquisition if allowed
- **AND** mismatched bytes or unavailable evidence remain visible
