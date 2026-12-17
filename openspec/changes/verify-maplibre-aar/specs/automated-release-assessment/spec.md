## ADDED Requirements

### Requirement: Verify the selected MapLibre AAR and classes.jar
The assessment SHALL allow one bounded acquisition of the exact MapLibre
Android SDK 13.3.0 primary AAR from the configured Maven registry when both
phases supply the matching whole-file and classes.jar fingerprints. The
recorded size SHALL fit the specific response ceiling and shared budgets.

#### Scenario: An exact published archive matches both phases
- **WHEN** the archive and exact classes.jar member match the captured SHA-256 and length
- **THEN** the assessment SHALL bind both inputs in each phase to one provider receipt

#### Scenario: Required archive or member proof differs
- **WHEN** the archive bytes differ, the exact member is missing or different, or transport cannot stay within the bound
- **THEN** the missing or different proof SHALL remain incomplete
