# Kotlin 2.5.0 historical decision brief

PR [#254](https://github.com/Mekate-Studio/Mobi/pull/254) adopted the stable
Kotlin/compiler/exporter 2.5.0 tuple and pinned delegated Android Gradle 9.8.1.
The merged source `e9c2a73115854e76ce5221ba56aba06404f6da99` has the same tree
as approved adoption commit `35440a002ea0f28721dd11933093f577dc3db686`.
This retrospective explains that decision; it grants no new acceptance,
replay, adoption, merge, delivery or workaround-retirement authority.

## What adoption buys Mobi

Mobi moves its shared Kotlin behavior and native Swift-export boundary from
2.5.0-RC to the stable release while retaining Toolchain 0.14.1 and Metro 1.5.0.
Both measured phases passed Android host tests (94 each), Android Debug,
iOS PullRequest simulator tests and iOS simulator Debug. Both verified 277/277
selected JARs and 1,042 advisory queries. The measured candidate introduced
zero blocking IDs and resolved zero. Stable status is a maintenance benefit;
this packet does not establish a security improvement or an app API improvement.
All existing workaround dispositions remain in force.

## Exposure and remaining uncertainty

The historical choice accepted **43 High findings**, required controls for
**two further High Gradle findings**, and excluded **13 findings (eight Critical,
five High)** within the measured scope. Severity stays unchanged. A passing
build or absence of a loaded class does not establish general safety.

The approved operations were Android host tests and synthetic-signing Debug
builds, iOS PullRequest simulator tests and simulator Debug builds, and isolated
local reassessment on the same tuple. The host was trusted single-user Apple
Silicon macOS, with task-owned build/temporary paths, reviewed public HTTPS
inputs and no delivery credentials. Build tools still process repository,
archive, metadata and network inputs. A compromised input or a newly exercised
code path can expose the host, corrupt build outputs or interrupt work.

| Residual group | High IDs | Practical surface, controls and uncertainty |
| --- | ---: | --- |
| Bouncy Castle provider | 3 | Selected Lint/Toolchain provider bytes remain relevant to signature, key and ASN.1 processing. Acceptance is limited to the four measured local jobs and exact JARs; affected-path reachability is not generally disproven. |
| Lint compiler tooling | 6 | JLine terminal/viewer/search and Protobuf parsing are bundled tooling paths. Repository/external inputs may reach parsers; interactive or remote-terminal use was not authorized. The packet retains open call-path questions rather than claiming non-use. |
| Effective Gradle configuration | 4 | Project-supplied registry paths, snapshot verification, TestKit temporary paths and repository filters depend on settings, properties and init scripts. New configuration can change applicability; the named local operations bound acceptance. |
| LZ4 extraction | 1 | Native extraction touches the local filesystem. Owner-only extraction/temp directories reduce other-user interference. A prior private-extraction check does not prove ordinary or hosted-build behavior. |
| LZ4 inputs | 2 | Compression/decompression consumes selected build inputs. Input provenance and actual call paths remain uncertain; malformed data can still disrupt tooling. |
| Other build-tool inputs | 5 | JDOM XML, compressed jose4j data, jsoup XML, BeanUtils properties and Guava deserialization depend on what selected tooling processes. Restricting jobs and inputs narrows exposure; it does not prove those paths unreachable. |
| Toolchain Jackson | 7 | Bootstrap JSON parsing and typed-value handling use selected Jackson 2.13.5. Parser configuration and input provenance remain review conditions, including potential resource exhaustion or unsafe processing. |
| Toolchain networking | 15 | Jetty/Netty client, compression, authentication, filtering and TLS paths remain in the bootstrap tooling. Public HTTPS providers and named jobs bound use; optional listeners and servers are outside approval. Malicious responses or changed configuration remain possible. |

These eight groups sum to 43; the retained decision's per-ID table remains the
authoritative mapping. The table above summarizes uncertainty, not new runtime
proof. Exposure is primarily on the build host; this evidence does not establish
which bytes ship in application artifacts.

## Two conditional Gradle registry controls

`GRADLE-2026-0006` requires a fresh Gradle user home for each qualification phase,
recreated after interruption, with daemon registries excluded from restored
caches. `GRADLE-2026-0009` requires creating that home with mode **0700 before
any daemon starts**, on the trusted single-user host. These controls narrow
registry/process-lifetime and other-user filesystem exposure. They do not
retroactively repair an exposed registry or authorize persistent/shared hosts.

The maintainer pays for private storage, cold resolution/build time, cleanup,
and restarting with a new home after abnormal termination. Keeping a warm
persistent registry would save time but needs separate evidence and approval.
Restoring daemon state to recover cache speed defeats the recorded condition.

## Thirteen scoped exclusions

All eight Criticals remain recorded: three Log4j findings (SocketServer,
JDBCAppender, Chainsaw) lacked the named classes in the measured carrier;
Gradle version-catalog generation and precompiled-plugin accessors lacked their
configuration prerequisites; two Bouncy Castle paths (GOST/CTR and PKIX
name-constraint validation) and Netty server SNI/mTLS lacked affected-class
loads in the observed phases. The provider itself did load; this is narrower
than excluding the whole library. Runtime observations covered 42 JVMs per phase.

The five High exclusions were three further Log4j paths (JMSAppender,
Chainsaw/SocketAppender on old Java, JMSSink) absent from the carrier, Gradle
SFTP repositories (observed repositories were HTTPS), and Netty Linux epoll
(outside the macOS host scope). Exact IDs and carrier conditions remain in the
retained per-ID decision. Reopen these exclusions when carriers, hosts,
repositories, settings/plugins, exercised APIs or operations change. Shared
runners, standalone Lint, optional servers and credentialed delivery cannot
inherit them.

## Alternatives and costs

- **Wait on RC:** avoids the compiler change and its qualification work, but
  retains the same measured blocking advisory IDs and the prerelease baseline.
- **Reduce scope:** omit an affected operation or tooling path and qualify the
  smaller graph. This may reduce exposure, but loses build/test coverage; skipping
  standalone Lint alone does not remove bundled Lint bytes from other jobs.
- **Qualify supported fixes:** update owning Toolchain/Lint/Gradle components
  and their compatible tuple. This can remove vulnerable bytes but requires new
  selected graphs, provenance, paired native checks and a separate decision;
  forcing transitive replacements without proof is not an established fix.
- **Broaden host or delivery scope:** separately measure persistent/shared
  state, release packaging, signing and delivery. This costs qualification and
  review and introduces credentials and operations absent from the local packet.

## Binding and renewal

The original assessment is run `1508b24b0f3bed4f2b4668d75b1e6e5e`, sealed as
`5a755f9a2429049bd94b623abbe8ffa256afe29968ea1f0e8e682e152b7c00d0`, created
2026-12-25T13:55:02Z. The retained approval was recorded at
**2026-12-25T15:40:56Z** and required evidence refresh by **2026-12-25T15:47:21Z**.
It covered one scoped adoption PR and bound the final content fingerprint
`335bb1160b3d1f64f64fb5a1b5c8491b1af00115ab2638402120b734b0ce2f4a` and the
exact 43 residual IDs and two conditions. The retained revalidation records
`packet_verified`. PR #254 records the subsequent merge. Future decisions
must match their own source, policy, selected artifacts, operation scope and
freshness window.

The final full assessment charged **237/384** provider requests; the retained
backlog records **263 combined** after publication refresh. This is historical
accounting, not a fresh 384-request allocation for replay. No provider requests
or native qualifications were performed for this documentation increment.

[Retained evidence identities](retained-evidence.json) bind the read-only
inputs used here. Full graphs, logs, receipts and the per-ID risk table remain
in the original ignored local packet; they are not published or relocated by
this change. A clean public clone has this explanation and the public PR, not
those private local files. The [Renovate baseline](renovate-baseline.md) records pinned local extraction
and resolved bundled presets. This is a regression reference for decision
clarity, not proof that the unified workflow is operational.
