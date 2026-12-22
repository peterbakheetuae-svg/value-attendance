Small browser helpers of the web app (`window.VaTools`), copied to `tools/` next to the web build by app.yml.

- `va-tools.js` — ours: the PDF viewer / print, and an upload that reports its progress.
- `pdfjs/` — unmodified files of the npm package pdfjs-dist 6.2.108 (Apache-2.0; legacy build, for older Safari), served from
  the app's own origin because the enforced CSP allows `script-src 'self'` only. `wasm/`: the decoders of scanned documents.
  To update: `npm pack pdfjs-dist@<version>` and copy the same files.
- `test/` — Playwright, under the production CSP.
