## Purpose

Retain bounded structural protobuf schema changes as evidence for Mobi's automated release-impact assessment.

## ADDED Requirements

### Requirement: Schema analysis uses complete bound endpoints

The assessment SHALL acquire both regular-file endpoints for protobuf schemas through the existing Git transport. Existing text, identity, mode and aggregate bounds SHALL apply; missing or changed endpoint evidence SHALL remain incomplete.

#### Scenario: An API comparison supplies only a patch

- **WHEN** a changed protobuf schema appears in an otherwise small comparison
- **THEN** the assessment obtains exact endpoint text before structural interpretation

### Requirement: Supported schema records preserve structural changes

The reader SHALL preserve proto2/proto3 dialect, package, nested declaration owners, field numbers/types/labels/options, oneof membership and enum values/order. It SHALL bound text, tokens, depth, names, records and interpreted bytes, and refuse unsupported or malformed syntax without crediting partial facts.

#### Scenario: A field changes type or number

- **WHEN** supported endpoint schemas change a field's type, label, tag or options
- **THEN** the old and new records remain distinct in structural evidence

#### Scenario: Oneof alternatives change

- **WHEN** a supported schema changes an alternative's field type, tag or group membership
- **THEN** records retain its containing message scope, oneof group and presence without proving generated ownership

#### Scenario: Input exceeds supported grammar or bounds

- **WHEN** a schema contains unsupported constructs, malformed tokens or excessive nesting/records/text
- **THEN** analysis reports an explicit incomplete reason and no complete structural result

### Requirement: Structural schema evidence preserves ownership blockers

The impact stage SHALL classify schema changes separately, retain generated-code/selected-graph ownership as unproven, and require the four existing native qualification checks. Schema names or absent authored matches SHALL NOT prove irrelevance, compatibility or retirement.

#### Scenario: A changed schema has no authored app matches

- **WHEN** supported schema records change without an authored Mobi reference
- **THEN** impact remains incomplete with a generated-owner gap and the native test/build obligations
