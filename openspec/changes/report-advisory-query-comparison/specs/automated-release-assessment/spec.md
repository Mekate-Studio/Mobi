## ADDED Requirements

### Requirement: Compare the bindings in the paired advisory query receipts

The assessment SHALL compare the exact OSV query sets and their
advisory bindings when both phases have complete, digest-bound query
receipts. The result SHALL keep its scope explicit and preserve the broader
assessment's existing provenance and security requirements.

#### Scenario: An advisory keeps its ID and changes query bindings

- **WHEN** both receipts are complete and an advisory ID appears in both phases with different matching queries
- **THEN** the comparison reports the changed binding alongside query and advisory overlap

#### Scenario: A phase cannot support a comparison

- **WHEN** either receipt is incomplete, malformed, outside bounds, or contains an advisory bound to a query absent from that phase
- **THEN** the comparison records an incomplete result without claiming changes
