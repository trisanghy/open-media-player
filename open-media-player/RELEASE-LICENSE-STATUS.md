# 0.10.0 redistribution checklist — pending

This document is a work-in-progress status record, not the completed RELEASE-LICENSE-REVIEW.md required by the stable publication gate.

- [x] First-party GPL-3.0-or-later full license and explicit scope.
- [x] Declared macOS and Windows direct runtime dependency inventory, upstream references and common license texts.
- [x] Exact NAudio copyright and MIT notice.
- [x] Build configuration copies notices and texts into new Mac app and Windows publish output.
- [ ] Test the new packaging on both native targets; verify installed license files.
- [ ] Resolve and archive exact transitive NuGet and runtime licenses and notices; inspect every VLC module and build flag.
- [ ] Match shipped native VLC/VLCKit binaries to full corresponding source and compilation/configuration materials; establish a compliant method of making these available to recipients.
- [ ] Verify LGPL replacement/relinking rights, GPL/LGPL compatibility, runtime redistribution terms, codec restrictions and asset provenance.
- [ ] Complete release review with source SHA, binary SHA-256, SBOM/notice inventory and reviewer record; only then create RELEASE-LICENSE-REVIEW.md.

Do not claim a stable release or bypass the existing parity and redistribution gates.
