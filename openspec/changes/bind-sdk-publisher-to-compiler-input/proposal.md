## Why

The assessment verifies the selected Android 37.0 SDK platform archive, while
the compiler library report still treats the same selected JAR as an
unsupported Maven cache input.

## What Changes

- Recognize the scoped SDK classpath input in compiler evidence.
- Bind its publisher proof independently for each matching phase and report
  the match separately from Maven coverage.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

The paired compiler library and security evidence in the local assessment.
