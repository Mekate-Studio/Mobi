## ADDED Requirements

### Requirement: Observe the selected Android SDK JAR around native commands

The assessment SHALL record bounded before-and-after observations of the exact selected SDK JAR around both owned Android validation commands. A phase MAY report command-window coverage only when both windows preserve the captured file identity and every supported invocation selecting that JAR is enclosed by exactly one recorded window. The assessment SHALL keep exact invocation-time reads unproven.

#### Scenario: Stable endpoints bound to selected spans

- **WHEN** both Android validation commands succeed and their SDK fingerprints match the post-build selected identity, the file identity agrees, and every selected compiler span is enclosed by one command window
- **THEN** the compiler-input report records the publisher match and scoped window coverage while retaining the exact-read gap

#### Scenario: Missing, changed or ambiguous observations

- **WHEN** any required endpoint is absent, changes, or fails to enclose a selected compiler span uniquely
- **THEN** the report leaves window coverage unproven and preserves any independently verified publisher match
