## ADDED Requirements

### Requirement: Corroborate historical short prerelease publication records

The assessment SHALL use the bounded complete Kotlin release listing and its
exact tag advertisement to classify an older short prerelease publication
whose title and tag agree on namespace and channel but omit an ordinal in
one label. The exact advertised target SHALL carry an independently
recognized numbered build in that namespace and channel. Classifications
SHALL be historical-only and report input bindings and bounded examples.

#### Scenario: An older short name shares a numbered build target

- **WHEN** the exact official record, historical namespace, channel and
  advertised numbered build target agree
- **THEN** the catalog accounts for the record as historical and preserves
  its exact tag and publication evidence without assigning a canonical version

#### Scenario: The evidence is incomplete or conflicting

- **WHEN** the exact record or target is missing, ambiguous or conflicting,
  the namespace is same or newer, or the catalog is truncated
- **THEN** the record remains unresolved and the historical rule grants
  no candidate selection or tag-alias authority
