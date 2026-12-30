# Toolchain notes for the assessed upgrade interval

The approved Toolchain rule requires official notes for every published
release newer than the checkout's installed baseline and no newer than the
selected candidate. The baseline still supplies the source identity and
starting point for the diff. Its own release notes are outside the upgrade
interval. The rule uses the actual version bounds, so an adjacent upgrade
checks a narrow interval and a checkout that skips releases checks the
releases it crosses.

The catalog keeps Amper 0.1.0, 0.1.1, 0.1.2, 0.1.3 and 0.1.4 visible as
missing notes. The notes prerequisite blocks patch preparation and paired
qualification when one of those versions falls inside a selected interval.
Toolchain 0.2.0 has an exact publisher announcement. The verifier binds the
article to the verified release identity and tag commit before granting
notes coverage. [Earlier launch-era search](2026-12-27-toolchain-launch-era-notes.md)

| Historical control | Release notes required | Result |
| --- | --- | --- |
| Amper 0.1.3 → 0.2.0 | 0.1.4 and 0.2.0 | Refused because intermediate 0.1.4 lacks notes. The candidate's own publisher notes verified. |
| Toolchain 0.14.0 → 0.14.1 | 0.14.1 | Passed the notes gate and verified the four-commit source interval with six changed paths. |

The old interval is a negative control for a crossed release. The adjacent
0.14.0 → 0.14.1 pair is the adopted positive control. The default rotation
used controlled catalogs, the retained official catalog snapshot, and exact
official requests for the historical endpoints and 0.2.0 announcement.

Resume was exercised by injecting a transient failure at the 0.14.1 release
request, after 31 requests. A changed sealed tag advertisement was refused
without altering the checkpoint. Once restored, the run reused the original
receipts and deadline, finishing at **42 of 384 requests** and **7,157,084 of
268,435,456 bytes**, with **23 official HTTPS receipts**.

Offline controls also exercised the normal assessment entry point. They
proved that a missing-notes release above the selected candidate is visible,
then blocks when selected. The installed baseline's missing notes remain
visible outside the interval. The verifier refused an incomplete catalog,
missing or stale evidence, and a forged passing outcome. The restored packet
verified, with no additional provider requests for these controls.

Run `1cec499ba83ee62fb2ce25daf0b380ee` sealed packet
`84d1fe5a889f6ec2614003fda7fbdc0140ccacbbdd627778c25f74e7a0c60e90`.
The historical controls establish the notes gate and source interval only.
Maven-only Toolchain prerelease publication and Metro publisher attestation
retain their existing required-evidence behavior.
