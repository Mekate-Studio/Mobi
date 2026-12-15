## Decisions

Bind the Maven coordinate, primary JAR URL, publication authority and transport
receipt before checking an archive claim. For a sidecar, revalidate the retained
response body and parse it with the compiler library checksum parser. Full-body
authority uses the original body receipt's digest and size.

Apply the existing 32-claim acquisition cap after reusing available evidence.
Pending publication work keeps deferring new archive acquisitions. A classifier,
AAR member, mismatched receipt or ambiguous source cannot supply primary JAR
evidence.
