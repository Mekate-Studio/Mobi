## Context

TeamCity exposes a single named Maven archive member through metadata and
content endpoints. The dev Maven repository can deliver the equivalent versioned
JAR through the existing signed CDN hop.

## Decisions

Choose the first descriptor in the current window with a corroborated
checkout and an exact listing for the exporter after the usual utility checks.
Reuse the existing path, size, archive-header and full SHA-256 comparison.
The general HTTP response limit stays at 8 MiB. Only an exact versioned
exporter JAR GET on the supported TeamCity member or dev registry path may use
up to 12 MiB. The registry may use one checked signed hop for the same path.

The exporter sample costs at most four additional physical requests and
shares the existing aggregate request, byte and time limits. It carries
authority over the one named JAR's bytes. Canonical release identity, the
compiler companion and full exporter coverage remain open.

## Verification

Run the contract suite and replay the prior packet without inventing a
missing exporter receipt. Verify a fresh full assessment and record the
exporter response sizes, request counts and remaining gaps.
