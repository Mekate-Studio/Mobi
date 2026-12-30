# Historical Toolchain prerelease eligibility

The default rotation tested three cases under one provider ledger. It used
the exact historical 0.14.0 wrapper files, retained official release and
source evidence, the retained JetBrains Maven development listing, and one
controlled publisher-backed release candidate.

| Case | Eligibility result | Evidence |
| --- | --- | --- |
| 0.14.0-dev-4632 | Refused before patch preparation | Exact Maven-listed development version with no canonical release record or advertised release tag. |
| 0.14.0 → controlled 0.14.1-RC1 | Passed | Fixture publisher record marks it as a prerelease, and its notes, advertised tag, resolved commit, and one-commit interval agree. |
| 0.14.0 → 0.14.1 | Passed | The historical stable publication, notes, tags, commits, and four-commit interval covering six paths verified. |

The retained feed has 787 Maven-only prerelease identifiers. The catalog
keeps all 784 numbered development builds visible, including the 102
versioned above stable 0.14.1. The three suffixed identifiers remain visible
as unresolved Maven prerelease entries. Unknown spellings, conflicting tag
evidence, and Maven-only RCs retain their existing blockers. A known
development build stays outside the candidate queue, and explicit selection
returns the reason for refusal. The stable control used the same catalog
containing these entries.

A controlled interruption stopped the disposable process after it wrote
an official adjacent comparison receipt. Resume refused a changed sealed
fixture and preserved the original report and ledger. Restoring it allowed
the same run to reuse the comparison receipt, advancing from 27 to
**31 of 384 requests** and ending at **5,557,964 of 268,435,456 bytes**. The
run used retained and controlled responses throughout. An earlier disposable
setup had the 0.13.0 wrapper and stopped at the baseline guard before the
controls. The qualifying checkout used checksum-verified 0.14.0 wrappers.

Offline controls refused a moved tag, unbound publication or incorrect
publisher channel, selected development build at the normal entry point,
missing, changed or stale bytes, and a forged passing result. They also
verified that Maven-only RC or conflicting tag evidence stayed unresolved.
These checks spent zero additional provider requests. The restored packet
verified.

Run `30e054fa9f9e837cc59d16da7d540655` sealed packet
`40af51fafabe4e09bef1fb238d5e4e891a46680f0b13ef5bcd107ec84a24d417`.
This establishes the release eligibility distinction. Archive-byte
verification for the development build and the broader assessment
prerequisite remain open.
