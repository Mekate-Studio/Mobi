## ADDED Requirements

### Requirement: Verify retained selected Android SDK platform bytes

The verifier SHALL compare the retained Android 37.0 SDK platform input and
properties in each phase to the official publisher archive acquired within
the fixed scope and bounds.

#### Scenario: Both selected inputs match the published archive

- **WHEN** the archive passes the catalog checksum and both selected
  fingerprints and package property digests match their exact members
- **THEN** the result records the publisher correspondence in both phases

#### Scenario: The exact publication or captured bytes cannot be proved

- **WHEN** the catalog, archive or packet is missing, ambiguous, malformed or
  inconsistent, or either phase differs
- **THEN** the targeted verification remains incomplete
