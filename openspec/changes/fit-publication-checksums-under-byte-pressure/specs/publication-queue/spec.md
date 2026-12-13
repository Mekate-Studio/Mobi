## ADDED Requirements

### Requirement: Admit compact checksum responses under aggregate byte pressure

The publication queue SHALL admit a 512-byte whole-file checksum reservation when the standard reservation exceeds remaining aggregate headroom and the smaller reservation fits every existing queue limit.

#### Scenario: An exact small sidecar fits

- **WHEN** a whole-file sidecar fits the allowed compact reservation and passes the existing receipt and checksum validation
- **THEN** each phase earns only its independent selected-byte match

#### Scenario: A sidecar exceeds the compact reservation

- **WHEN** a compact sidecar exceeds its response cap
- **THEN** the queue charges its reservation, retains the publication as pending, and continues bounded work without reissuing that compact request in the same checkpoint
