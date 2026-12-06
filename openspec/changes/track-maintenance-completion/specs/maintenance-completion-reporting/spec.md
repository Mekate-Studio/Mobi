# Spec Delta

## Purpose

Give maintainers a finite, evidence-linked view of completion criteria for automated local release assessment and its separately approved adoption workflow.

## ADDED Requirements

### Requirement: Stable completion milestones
Each assessment packet and summary SHALL expose the four maintenance milestones: official interval evidence, selected-input provenance, security/provider coverage and approval-to-adoption handoff. The report SHALL retain source identity, candidate scope, supporting stage states and unresolved requirements without inventing a completion percentage.

#### Scenario: Passing native checks with incomplete assessment
- **WHEN** native qualification passes while upstream or security evidence remains incomplete
- **THEN** the matrix retains passing supporting checks and incomplete milestones with evidence-linked gaps

### Requirement: Conservative completion reporting
Missing stages, absent phase evidence, unknown security gaps, catalog gaps and operation failure MUST remain explicit blockers. Completed advisory queries MUST NOT imply complete selected-input provenance or security comparison. An unimplemented adoption handoff MUST remain unimplemented even for an otherwise complete assessment.

#### Scenario: Unrecognized security requirement
- **WHEN** a security gap has no known provenance or provider classification
- **THEN** it remains an unmapped blocking requirement in the matrix

#### Scenario: No candidate was qualified
- **WHEN** an assessment contains no started candidate
- **THEN** the matrix reports no candidate evidence rather than claiming workflow completion

### Requirement: Reporting grants no authority
The matrix MUST preserve the existing assessment decision, prerequisite gate and authorization boundaries. It SHALL be included in new packet digests; replay of an older packet SHALL remain separate evidence without changing that packet or renewing its freshness.

#### Scenario: Complete assessment still needs human decisions
- **WHEN** all required assessment stages pass and blocking findings require a human decision
- **THEN** the matrix records those decisions without granting approval or hiding the unimplemented handoff
