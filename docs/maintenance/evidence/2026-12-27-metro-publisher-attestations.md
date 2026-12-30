# Metro publisher attestation check

The replay extended the sealed Metro 1.4.5 → 1.5.0 archive packet
`cfeabe2eb825c0e046b65024aa4daa8b`. It queried Metro's repository-scoped GitHub
attestation index by SHA-256, starting with both compiler JARs. It then
checked the common runtime, JVM runtime, iOS ARM64 runtime and iOS
simulator ARM64 runtime for both versions. Ten versioned archives have eight
distinct digests. The identical common and JVM runtime bytes still have
separate tag and commit expectations per release.
[GitHub attestation API](https://docs.github.com/en/rest/repos/attestations)

GitHub returned **HTTP 404 for all eight distinct digests**. The report
records publisher evidence as unavailable for all ten archive entries.
A 404 leaves the cause unresolved. Both release records also have empty
asset lists. The replay leaves commit-to-binary attestation open. The Maven
archive checks and retained Mobi Android and iOS simulator checks remain
verified in the parent packet.
[Metro archive and Mobi evidence](2026-12-27-metro-archives-adopted-pair.md)

The original ledger started at 40 requests and 15,791,403 bytes. The
controlled connection failure at the second compiler paused the continuation
at 42 requests. An edited ledger counter was refused. Restoring it allowed
resume under the original deadline, **384-request** cap and **256 MiB** cap.
The final count was **52 requests and 22,082,859 charged bytes**. It includes
the reserve charged for the simulated failure and the repeated failed
lookups. The parent report and ledger remained byte-identical.

Offline replay of the continuation reproduced the incomplete result.
Resealing the report with a positive attestation claim or changing a retained
HTTP result caused refusal. Controlled contract tests also cover an empty
listing, a wrong repository ID, a listing over the entry limit, and wrong
tag or commit expectations. These exercise the workflow with controlled
inputs. The live replay had no bundle for a positive publisher signature
verification.

With an official bundle and a local trusted root, the verifier uses the
GitHub CLI offline to check the artifact digest, publisher identity, source
tag and commit, and SLSA provenance predicate. Archive and attestation data
stay in ignored local storage.
[GitHub CLI verifier](https://cli.github.com/manual/gh_attestation_verify) ·
[GitHub offline attestation guidance](https://docs.github.com/en/actions/how-tos/secure-your-work/use-artifact-attestations/verify-attestations-offline)
