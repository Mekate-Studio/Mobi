## Why

Android's selected resource-class JAR has a compiler input fingerprint. The
delegated Gradle observation needs the producing task's output identity to
account for it as a local build artifact.

## What Changes

- Capture the exact declared R.jar from the executed Android debug resource task.
- Bind its path and fingerprint to the captured Android compiler classpath.
- Keep missing, skipped, changed and ambiguous evidence unresolved.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

The delegated Android assessment observer and selected-input reporting.
