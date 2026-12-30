# Controlled Bundler lock generation and resume

The disposable source checkout started at
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The control used Ruby 4.0.6,
Bundler 4.0.8, and local copies of all 99 archives named in Mobi's committed
`Gemfile.lock`. Bundler reproduced the committed lock with
`bundle update fastlane --local --conservative`.

The candidate supplied a locally rebuilt Fastlane gem, version
`2.238.999999`, and a small fixture gem, `mobi-bundler-resume-proof` 1.0.0.
Bundler's conservative local update generated the checked diff. It changed
the Fastlane version and added the new dependency edge and its locked gem.
The other 98 versions, the source, Ruby platform, Bundler version and exact
`Gemfile` bytes were preserved.

The exact-version Fastlane assessment accepts the solver lock plus local
gem archives and an explicit Ruby executable. It retains the solver lock
and archives in the ignored run, checks their hashes before resuming, and
qualifies both versions in fresh workspaces. The qualification uses the
pinned Bundler to install locally with the frozen lock, runs `bundle check`,
loads Fastlane and compares the loaded gem versions with the lock.
The packet binds the exact lockfile edit, both qualification receipts and
the attempt checkpoint.

Assessment `1a83187f8df5cfb0d4e13cb1a887033a` was interrupted after the
baseline passed and candidate qualification started. The runner refused a
deliberately modified retained gem without changing the saved report or
budget. With the original archive restored, the same assessment resumed
against the same patch and deadline at **0 of 384** provider requests. It
cleaned the interrupted workspace and passed both frozen installs on the
second attempt. The packet verifier confirmed the retained inputs, exact
patch and qualification receipts. The assessment records missing upstream
and security evidence, and carries no adoption authority.

The fixture version and archives exist solely for the rehearsal. RubyGems
publication provenance, advisory review and Fastlane delivery remain open.
The solver diff, local cache receipt, interruption evidence and verified
packet are under ignored `.maintenance/bundler-resume-proof/`.
