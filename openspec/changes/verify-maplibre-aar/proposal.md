## Why

Both retained Kotlin phases selected the same 17,854,054-byte MapLibre
Android SDK AAR and the same classes.jar. The ordinary 8 MiB transport cap
cannot acquire the captured archive for publisher-byte comparison.

## What Changes

- Admit one capture-sized request for the exact MapLibre 13.3.0 AAR when
  both phases supply matching archive and classes.jar fingerprints.
- Use that response to check the whole archive and its exact member.
- Record the result for both retained phases under the existing budgets.

## Capabilities

### Modified Capabilities

- `automated-release-assessment`
