## ADDED Requirements

### Requirement: Corroborate Kotlin public build checkout revisions

The assessment SHALL use the bounded public Kotlin build scope for an exact
dev descriptor with a valid coordinate and official repository whose SCM
revision is unavailable. It SHALL preserve the POM source gap independently
from any CI checkout evidence.

#### Scenario: An exact public build agrees with the resolved tag

- **WHEN** the captured advertisement, independently resolved tag and
  unique successful public build agree on the exact immutable revision
- **THEN** the packet records the CI checkout and its evidence scope

#### Scenario: The build or exact source identity remains unproven

- **WHEN** the tag moved, or the build record is missing, unavailable,
  truncated, ambiguous or inconsistent
- **THEN** the packet retains the incomplete checkout state and preserves
  any independently verified tag evidence
