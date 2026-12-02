# Selected compiler service metadata — December 2, 2026

The full automated assessment from main `1467bb4` passed both native phases but
could not connect changed service descriptors to selected compiler artifacts.
This implementation adds that connection using the existing independently
published plugin-byte checks, without another download or a classloading probe.

## Full assessment and bounded replay

The original full run took 38 minutes 44 seconds and used 362 of 384 provider
requests. Baseline and Metro 1.6.0 passed static quality, all 29 contract suites,
Android/shared tests, iOS PullRequest tests and both Debug builds. Its packet
verified without integrity/freshness reasons; owned workspaces were cleaned.
Advisory queries completed for both captured 633-query sets, each reporting
64 findings, including 29 High and three Critical. Broader provenance remained
incomplete; this did not establish a safe finding delta or authorize adoption.

The service replay ran at 16:10:10 UTC in 2.240 seconds, inspecting three unique
already retained bodies with zero new provider requests and zero native workers.
It rederived each phase's requirements from captured provenance and the bound
official Toolchain mapping, checked the original requirement digests, and
preserved the existing publication-byte bindings. Root descriptors were decoded
for both Metro compiler archives (seven each) and the shared Compose compiler
archive (four). Versioned OSGi metadata remained uninterpreted; no nested JAR or
versioned provider-class resolution was inferred.

The changed `CompatContext$Factory` contribution names
`dev.zacsweers.metro.compiler.compat.k2520_dev_4223.CompatContextImpl$Factory`.
The candidate's descriptor lists that provider, and its same-archive class
member is present in the exact selected Metro 1.6.0 compiler bytes. That artifact
has 14 captured compiler invocation scopes across Android and iOS simulator
compilation. These are selected-input/member observations, not proof that the
build instantiated that compatibility implementation. The baseline source
endpoint has no contribution for this added file; that is not an absence or
irrelevance claim about the full baseline classloader.

The outer candidate archive is SHA-256
`2045042c4f1e7d1c9905bf269832af884d565d8f32468ddd8a9fddf218e54a6d`
(6,485,673 bytes). The provider member is SHA-256
`0daeaf7f7d4e6b221a40c23ee48f0c9fda4ecbcb6a8f1ca6b8ca826d0053677e`
(1,492 bytes). Member hashes do not validate class definitions, assignability or
constructors, and matching source names do not prove source-to-publication
correspondence.

## Bindings and remaining decisions

- Original packet: `1c26235a5de65f48008479b0874a8fd0dac81374679c6704bcbe6566482eedd7`.
- Original report file: `2301a55da39d25b471670b087e64b5f8574b9f05b3d14fb89b9f2f772e4a3064`.
- Replay source: `be0a156d4a564674d17fe28980b6c6110e6b22e8fd51f0b66e67e2db5a08c5b3`.
- Source manifest: `d1f504dee1e26af18c189d55de3f00f25a816196c5f5617d102098c307802d31`.
- Replay driver: `2e868076a89ff9f407c65682098809288b623306844607e34814263cd07a5964`.
- Replay proof: `cb91cf53f00a2287b8ab914d01e2a443e74f2d1dc10911e999bc0371d4e31c60`.
- Proof file: `86b8e32601b4bcd20f4691b359e945ec8fdc37081eba5e675bfcb32348d55579`.

The source snapshot, driver, original packet/provider bodies, selected
projections and derived membership were verified before updating this record and
task metadata. Inventories, logs and source snapshots remain ignored evidence.
The 24 compiler-plugin ownership contracts cover service parsing, archive safety,
resource bounds, merged contributions, missing members and phase-specific byte
selection. Inspection preserves independent publication/advisory results on
failure. The [playbook](../release-assessment.md) records the supported scope and
limits; normal local/hosted gate receipts belong on the implementation PR.

The four original impact gaps remain: service consumption, protobuf generated
ownership, unsupported source formats and opaque binaries. Complete selected
classpaths, implicit/native/shaded provenance, publication/provider failures and
catalog gaps also remain. The existing Metro Renovate ceiling inconsistency is
still a separate decision. This scoped replay renews no release/advisory/native
packet or approval. Run fresh full automation after merge; manual new-release
assessment stays gated, with adoption, risk exceptions, signing and workaround
retirement reserved for explicit human decisions.
