## ADDED Requirements

### Requirement: Bind selected Android SDK JAR to its phase publisher proof

The paired assessment SHALL record a separate publisher match for the
Android 37.0 SDK classpath JAR only when its path, bound phase capture,
complete SHA-256 and byte count agree with the SDK platform proof.

#### Scenario: An exact phase matches

- **WHEN** the captured input identity and the published member match
- **THEN** the compiler result reports the SDK correspondence and retains the
  invocation-time evidence gap

#### Scenario: Only one phase has sufficient evidence

- **WHEN** a capture is absent or divergent
- **THEN** that phase remains unproven and another phase can retain its match
