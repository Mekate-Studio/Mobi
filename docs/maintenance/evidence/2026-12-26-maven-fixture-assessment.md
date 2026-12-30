# Controlled assessment of one Maven declaration

This rehearsal used Mobi's independent declaration of
`com.slack.circuit:circuit-foundation` in
[the Android module](../../../android-app/module.yaml). The baseline fixture
used the declared version `0.34.0`. Both JARs, both POMs, the candidate
versions, dates and all advisory responses were generated locally for this
rehearsal. They provide no information about published Circuit artifacts or
advisories.

The assessment read the fixture's Maven metadata and selected `0.34.999998`.
The newer fixture lead `0.34.999999` was one day old and failed the seven-day
age rule. It verified the SHA-256 sidecars against the POM and JAR bytes for both
phases. Each POM identified the exact standalone JAR coordinate. Two exact
Maven advisory queries used those verified inputs. The record
`MOBI-FIXTURE-ONLY-1` was bound to the fixture baseline, and the fixture candidate
response was empty.

The exact patch changed one dependency line in `android-app/module.yaml`.
The executor compiled and ran the same Java consumer in two owned phase
workspaces. Each phase checked the declaration and the JAR digest before
compilation, then exercised the version and behavior of the loaded class.
Both phases passed on Temurin 26.0.1 and released their workspaces. This
covers the fixture JAR and JVM consumer. Circuit source impact, the full
Android and iOS graphs and native app qualification remain outside this
proof.

Run `ccece9dcf4ea47009729f2188a99cf30` recorded the discovery, provider bodies,
exact patch, qualification and cleanup in one packet. It charged **12 of
384** acquisitions to the shared budget, all served by the sealed fixture
transport. Live provider requests were zero. The assessment stays incomplete
for official publication, source impact and security evidence.

Verification refused the original packet with the review clock moved past the
evidence freshness limit. It also rejected changes to the report's decision
state and to the retained candidate JAR. The original bytes were restored and
verified again. The ignored `.maintenance/maven-fixture-proof/` directory
contains the fixture generator, exact diff, verifier output and sealed packet.
