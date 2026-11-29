## Why

The assessment identifies selected compiler plugins but does not retain ordinary compiler library inputs. Its shared trace reader also labels every non-native invocation Android, including the JVM export tool. Download inventories alone cannot establish actual compilation use.

## What Changes

- Extract ordered explicit classpath, native library and friend/include inputs from executed compiler arguments.
- Classify Android/JVM invocations from executed settings and native invocations from their explicit targets; ambiguous scopes stay incomplete.
- Fingerprint owned input files/directories before cleanup under bounded time, file and byte budgets, including the private SDK copy.
- Reuse existing selected-artifact ownership evidence for exact file-byte matches and report download/selected-input intersections without declaring other downloads irrelevant.
- Exercise the capture with real filesystem contracts and replay both retained phases with explicit missing-byte states.

## Capabilities

### New Capabilities

- `compiler-classpath-capture`: bounded, ordered, scope-preserving evidence of explicit compiler library inputs and their byte identities.

### Modified Capabilities

None.

## Impact

Existing build-input and assessment capture, provenance summaries, contracts and compact evidence. No dependency adoption, new resolver, workflow expansion, implicit SDK enumeration or retirement.
