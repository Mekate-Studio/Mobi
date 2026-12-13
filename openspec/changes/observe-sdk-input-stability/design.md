## Decisions

Sample the exact phase-owned SDK JAR immediately before and after the Android test and Debug commands. Reuse the bounded classpath fingerprint and stat signature. Hash equality detects byte divergence, and the stat signature detects ordinary same-content replacement. No files are modified.

Match all observed SDK consumers to one non-overlapping command window apiece by the exact compiler span ID, argument digest and timestamps. Both windows must agree with the selected post-build fingerprint. Retained packets without observations still support the existing publisher comparison.

Report the observations with the bound publisher input and keep the exact-read gap. Endpoint observations cannot establish which bytes the compiler read, and a restored path may escape endpoint observation.
