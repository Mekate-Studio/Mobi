## Context

Kotlin's upstream repository links to the public TeamCity Kotlin project.
The compiler and Maven-artifact configuration exposes a bounded build query.
The adopted release control returned no exact record in the queried scope.

## Decisions

Apply the checkout check only after an exact dev descriptor confirms the
coordinate and official SCM repository but lacks an immutable revision.
Resolve the exact tag through GitHub and require agreement with the captured
advertisement before querying the exact build number.

Use one public configuration, request only build identity and checkout
fields, and limit the query to two rows and 5,000 scanned builds. Accept one
successful finished non-personal build with one Git checkout revision that
agrees with the verified source tag. Report empty, ambiguous, or unavailable
results and keep the Git observation when it succeeded first.

Share the existing response, request and deadline budget. The match accounts
for the CI checkout. Maven source binding and byte provenance remain open.

## Verification

Run the focused contracts, replay the previous packet and verify one fresh
automated assessment against frozen source.
