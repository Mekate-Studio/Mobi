# Metro and Kotlin compatibility in candidate planning

The candidate planner evaluates the effective target pair before patch
preparation when a proposed change affects Kotlin or Metro. It binds the
publisher table to the Git revision, tree and document blob selected at the
assessment cutoff. The Kotlin version must match exactly, and the proposed
Metro version must fall inside the publisher's inclusive range. An unchanged
pair and unrelated dependency changes require no compatibility request.
The installed configuration keeps its retained local qualification evidence.

| Historical control | Publisher evidence | Planning result |
| --- | --- | --- |
| Metro 1.5.0 with final Kotlin 2.5.0 | The exact Kotlin row begins at Metro 1.6.0 | Blocked before patch preparation |
| Metro 1.5.0 with final Kotlin 2.5.0 | The release-tagged Metro 1.5.0 table documents Kotlin 2.5.0-Beta2 | Blocked because the exact final Kotlin row is missing |
| Metro 1.6.0 with final Kotlin 2.5.0 | The exact pair is at the inclusive lower bound | Range check passes and the plan requires paired qualification |

The rehearsal verified publisher document revision
`a803c8a38ac88dce83c08714a7c162b9f86154c3` against the December 25 adoption
cutoff and replayed the tagged Metro 1.5.0 table as the Beta2 control. It used
1.6.0 solely as the publisher's range boundary. No Metro 1.6.0 release record
or artifact was requested. [Dated publisher compatibility table](https://github.com/ZacSweers/metro/blob/a803c8a38ac88dce83c08714a7c162b9f86154c3/docs/compatibility.md) ·
[Retained local qualification and publisher claim](2026-12-28-metro-exact-kotlin-pair.md)

The run paused at the Metro 1.5.0 release lookup after four requests. The
first three successful receipts contained the dated publisher document
and source binding. Resume refused a changed ledger, then reused those
receipts and kept the run ID and deadline after restoration. The completed
ledger charged **10 of 384 requests** and **3,188,010 of 268,435,456 bytes**.

Offline controls also proved that the normal candidate entry point blocks
the below-floor pair before patch preparation, that an ambiguous document or
a version beyond a bounded range is refused, and that unchanged or unrelated
tuples spend no compatibility requests. The packet refused missing, changed,
or stale evidence and a forged passing plan. The restored packet verified.
The controls spent zero additional provider requests.

Run `96046b8be3e9cc9a7d2e4f5c8bee7ed1` sealed packet
`ce2b9caa7224983b0bebc75825710a13b461b2bd1cdd200e51fe6933ef2dbfc7`.
The historical controls establish the planning gate. The publisher claim
for the installed Metro 1.5.0 pair remains open, and the range control
does not qualify an adoption.
