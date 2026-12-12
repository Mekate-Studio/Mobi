## ADDED Requirements

### Requirement: Bind selected repackaged JARs to exact published AAR members

The assessment SHALL use the bounded official AAR bytes to verify a captured
`libs/repackaged.jar` under the exact Maven cache coordinate. It SHALL retain
the selected member name and compare its independent SHA-256 and size.
Both phases and both supported member names SHALL share the AAR acquisition.

#### Scenario: Two selected members use one publication

- **WHEN** the selected exact paths and byte identities agree with their named
  members in the same official AAR
- **THEN** each selected input receives its own publication correspondence

#### Scenario: A requested member is missing or different

- **WHEN** the requested member cannot safely be read or its bytes differ
- **THEN** that input remains unresolved even if another member matches
