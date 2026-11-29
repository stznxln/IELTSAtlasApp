# IELTS Atlas — upstream project notice

This app bundles the IELTS Atlas web application created by the upstream
project:

- **Upstream project:** IELTS-practice (IELTS Atlas)
- **Author / repository:** https://github.com/sallowayma-git/IELTS-practice
- **Version used:** v0.6.3.2
- **License:** GNU General Public License v3.0 (GPL-3.0)
  — license text: https://github.com/sallowayma-git/IELTS-practice/blob/main/LICENSE
  (also distributed with the upstream release)
- **Release downloaded:** https://github.com/sallowayma-git/IELTS-practice/releases/download/v0.6.3.2/ielts-practice-0.6.3.2.zip
- **SHA-256 of that ZIP** (verified 2026-11-29 against the SHA256SUMS file
  published with the release):
  `de7eec1eac39db19ba03d3ee2a9e30dad7a46b81efdec3cc4dbe5fa5eac5a5b6`

## How the web content is used

- The web content is **not** committed to this repository. The CI workflow
  downloads the official release ZIP at build time, verifies its SHA-256,
  unzips it into `IELTSAtlasApp/Web`, and the Xcode "Bundle IELTS Web"
  build phase copies that folder into the app bundle.
- The web files are **not modified**. The only change is at runtime: the
  iOS shell injects a small overlay (`IELTSAtlasApp/Resources/mobile-adapter.js`
  and `mobile-adapter.css`) into the pages via WKWebView user scripts. The
  overlay only repositions the questions pane with CSS and adds a floating
  "题目" button, swipe gestures and a submit shortcut; it does not alter,
  re-parent or redistribute the upstream content itself.
- All credit for the practice content, question bank, scoring and learning
  features belongs to the upstream author. See the upstream repository for
  the full source and license.
