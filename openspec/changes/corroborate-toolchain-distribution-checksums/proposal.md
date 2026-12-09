## Why

Toolchain build-info corroborates a dev build's revision but supplies no
distribution checksum. The adopted archive is larger than the aggregate
provider evidence budget. Small official checksum declarations can narrow the
distribution lookup independently of downloading the whole archive.

## What Changes

- Join one revision-backed dev lead to its exact Unix and Windows wrapper pins
  and registry distribution checksum.
- Reuse the official artifact delivery constraints and common wrapper parsing.
- Retain the expected digest and all unproven evidence separately.

## Capabilities

### New Capabilities

### Modified Capabilities

- release-source-identity: Observe a declared distribution checksum for a
  Toolchain version with a corroborated companion revision.

## Impact

At most five additional provider requests per assessment, including wrapper
redirects, share the existing budget. No full archive download, dependency
change or qualification authority is introduced.
