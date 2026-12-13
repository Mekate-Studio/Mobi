# Publication progress after a byte reservation refusal

The December 12 paired Kotlin assessment paused the library queue after 78 of
210 publications. The next AAR required an 8 MiB reservation with 3,887,584
bytes still available in the shared assessment. Later 4 KiB checksum requests
could fit that headroom.

An offline replay used the same paired specifications, starting costs and
limits. It read captured transport responses from the two retained assessment
runs, verifying each successful fixture body against its recorded digest.
The queue progressed to 153 processed publications and kept 57 pending with an
explicit aggregate byte refusal. It verified 159 inputs per phase, up from
116 per phase in the original run. The 43 additional matches per phase came
from retained publisher SHA-256 sidecars. The replay reported 32 processed
publications with missing response fixtures, which provided no verification.

The replay charged 264,800,481 simulated aggregate bytes against the existing
268,435,456-byte limit and used seven of eight queue batches. It made zero
network requests. Fresh publisher and advisory coverage still require a new
assessment.

- Original assessment packet `ad6b2ab2f006f0544e49f2610c1edbcfda47baa5a774956e39b34e01481ac522`.
- Additional transport fixture packet `1b916fd87a570924bbcec56239c201857026331c9967d469f8b7b68a2c64881f`.
