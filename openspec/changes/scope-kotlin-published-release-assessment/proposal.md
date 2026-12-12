## Why

Kotlin's repository advertises thousands of build tags. Mobi needs to qualify
the newest eligible published update across the interval from its adopted
release. Repository-wide build-tag accounting currently blocks that decision.

## What Changes

- Use the official Kotlin releases and selected Maven listings for update coverage.
- Keep advertised tags and development listings as evidence with diagnostic counts.
- Require baseline, interval and candidate publication and source evidence.
  Preserve blockers for incomplete acquisition or uncertainty about a newer
  eligible published update.

## Capabilities

### Modified Capabilities

- `automated-release-assessment`

## Impact

Kotlin catalog interpretation and its assessment report.
