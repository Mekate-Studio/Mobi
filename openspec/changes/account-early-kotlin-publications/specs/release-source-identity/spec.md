## ADDED Requirements

### Requirement: Account for exact early Kotlin prereleases with non-version labels

The assessment SHALL account for a reviewed early Kotlin prerelease only when
the complete official listing contains its unique expected publication ID, tag
and date, the selected baseline is later, and the advertised tag object and
officially resolved commit match the reviewed source identity.

#### Scenario: An exact historical publication and source match

- **WHEN** the official Kotlin publication and exact tag object and commit agree
- **THEN** the catalog accounts for the record as historical and retains compact
  evidence without assigning a numeric version or candidate authority

#### Scenario: Evidence is unavailable or conflicts

- **WHEN** the listing is incomplete, identity or source changes, or the exact
  tag target is missing, ambiguous or unresolved
- **THEN** the record remains unreadable and the assessment retains its blocker
