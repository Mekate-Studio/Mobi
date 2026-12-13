## ADDED Requirements

### Requirement: Try capture-sized AAR downloads when the full reservation cannot fit

When the paired queue cannot reserve the standard archive cap at its
aggregate byte check, it SHALL allow a smaller cap only if an exact selected
whole archive supplies that cap and all existing limits admit the request.

#### Scenario: An archive and its selected member match

- **WHEN** the provider body fits the smaller cap
- **THEN** the verifier compares the complete archive and member independently
  with the applicable captured inputs

#### Scenario: The size hint is absent or insufficient

- **WHEN** no whole size fits, or the publisher body exceeds the selected cap
- **THEN** the affected publication stays unverified and retains the reason
