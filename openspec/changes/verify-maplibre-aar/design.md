## Decisions

The larger archive request is scoped to the exact publication on the configured
Maven Central endpoint. The reservation equals the selected whole-file size
and fits under an 18 MiB ceiling. Both phases must supply matching selected
identities. The existing queue meters the request and its bytes.

Verify the whole response before looking up classes.jar. The existing
expanded-member cap, ZIP validation and parser timeout apply.
