## Why

The automated assessment cannot interpret Java service-provider configurations or JVM API dumps. Patch lines alone cannot reliably identify provider membership or overloaded binary signatures, so the collector needs bounded full endpoint text for these formats.

## What Changes

- Retain small before/after files for these formats through the existing exact Git source transport, including complete API comparisons that otherwise need no fallback.
- Compare normalized service provider lists and complete JVM class/member signatures, preserving overloads, owners, flags and descriptors.
- Map reference leads to authored Mobi code and retain targeted native qualification obligations.
- Keep unsupported dialects, malformed inputs, dynamic service ownership and opaque binaries explicitly incomplete.

## Capabilities

### New Capabilities

- `jvm-source-format-assessment`: bounded structural interpretation of service configurations and supported JVM API dumps.

### Modified Capabilities

None.

## Impact

Repo-owned source acquisition and impact analysis, focused contract coverage and maintenance documentation. No dependency update, workflow expansion, policy exception or workaround retirement.
