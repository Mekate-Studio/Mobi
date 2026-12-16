## ADDED Requirements

### Requirement: Give selected evidence priority over the development compiler sample
The assessor SHALL collect the priority development compiler byte comparison
after selected-candidate evidence and within the original shared budget.
Existing channel listings, companion proofs and artifact identity requirements
SHALL apply.

#### Scenario: The selected assessment consumes the shared budget
- **WHEN** the remaining capacity cannot support the compiler sample
- **THEN** the report SHALL preserve the priority lead and an explicit incomplete reason and omit the unaffordable artifact reads

#### Scenario: The compiler sample fits after selected evidence
- **WHEN** the exact compiler member and both artifact responses fit and the required evidence corroborates them
- **THEN** the report SHALL retain the existing checkout and byte proof authority
