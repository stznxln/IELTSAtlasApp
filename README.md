# IELTS Atlas App (iOS)

A SwiftUI + WKWebView shell that turns the **IELTS Atlas** web app into a
mobile app. The full practice experience — question bank, reading/listening
practice, history and statistics — is the upstream web app running locally
inside the app; this repo only adds a native iOS wrapper and a mobile
reading mode.

- **Upstream project:** [sallowayma-git/IELTS-practice](https://github.com/sallowayma-git/IELTS-practice) (IELTS Atlas), **v0.6.3.2**, GPL-3.0. See [NOTICE.md](NOTICE.md).
- **Upstream usage declaration, in our own words:** the upstream author
  asks that the packaged site be used for personal self-study only — please
  do not publicly redistribute, re-upload or sell this app or the packaged
  site. This repo exists so one person can build it for their own phone.
- **Verified release ZIP SHA-256:** `de7eec1eac39db19ba03d3ee2a9e30dad7a46b81efdec3cc4dbe5fa5eac5a5b6`
  (checked 2026-11-29 against the SHA256SUMS file published with the
  v0.6.3.2 release).

## How the mobile reading mode works

The desktop reading page is a split screen (passage left, questions right).
On a phone that does not work, so the shell injects a small overlay
(`IELTSAtlasApp/Resources/mobile-adapter.js` + `mobile-adapter.css`) into
the pages at runtime:

- **Fullscreen passage:** the article fills the whole screen and scrolls
  vertically like a normal phone article (17px type, 1.75 line height).
- **Floating "题目" button:** a blue pill sits at the right edge of the
  screen. Tap it (or **swipe left** on the passage) and the questions open
  as a small floating window over the article, with its own **提交** and
  **✕** buttons in its header. Tap the backdrop, swipe right on the
  questions, or tap ✕ to close it. The button can be dragged to any spot
  on the screen (a short tap still toggles the panel).
- **Nothing is rebuilt:** the questions pane stays exactly where the page
  put it in the DOM — only CSS repositions it — so answering, drag-drop,
  submit, scoring, highlighting and notes all work exactly as on desktop.
  After you submit, the results automatically pop the questions window
  open so you can see your score.
- The bottom Part 1/2/3 question-number bar stays as a compact footer.
- The home (library / stats) pages get a light single-column layout with
  44pt tap targets.

## Project layout

```
IELTSAtlasApp.xcodeproj/          Xcode project (iOS 17.0+, iPhone, no asset catalog)
IELTSAtlasApp/
  IELTSAtlasApp.swift             @main App entry
  ContentView.swift               Hosts the main web view + practice popup cover
  AtlasWebView.swift              WKWebView wrapper, popup handling, JS dialogs,
                                  adapter injection, shared process pool
  Resources/
    mobile-adapter.js             Reading-mode overlay (floating questions, swipe)
    mobile-adapter.css            Reading-mode layout + home-page tweaks
  Web/                            (NOT committed) upstream site, downloaded by CI
.github/workflows/ios-unsigned-ipa.yml
NOTICE.md                         Upstream credit + license
```

## How to build

This computer has no Xcode, so the build runs on a free GitHub Actions
macOS runner (Xcode 16.4 — **not** 16.2, whose iOS 18.2 SDK has no matching
simulator runtime on the runner):

1. Push this repo to GitHub.
2. The `Build unsigned IPA` workflow runs on push (or run it manually from
   the Actions tab). It downloads the official v0.6.3.2 release ZIP,
   verifies its SHA-256, unzips it into `IELTSAtlasApp/Web`, builds the app
   unsigned, and uploads the `unsigned-ipa` artifact.
3. Download the `unsigned-ipa` artifact, unzip it, and **sign the .ipa
   yourself** (AltStore / SideStore / TrollStore / personal developer
   certificate) before installing — the unsigned IPA will not install as-is.
4. v1 has **no app icon** (the project deliberately ships without an asset
   catalog, because including one previously broke the cloud build).

## Known limits (v1, please verify on a real phone)

- **Score saving after a reading test is not yet proven on-device.** The
  site opens the reading page with `window.open` and reports the score back
  via `window.opener.postMessage`. The shell keeps both pages in one shared
  `WKProcessPool` and hosts the popup in a second WKWebView so this should
  work, but it **must be verified on a real phone** — do a short practice
  run and check the score lands in the history/stats.
- **Listening practice needs your own local extension files.** Those files
  are not part of the public upstream release, so they are not included in
  this build.
- **Data lives in the app's WKWebView storage** (IndexedDB / localStorage):
  practice history and settings stay on the phone, inside this app.
- The app is portrait + landscape capable, but the reading mode is designed
  for portrait phones.
