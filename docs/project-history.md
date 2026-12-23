# Forditva: project history

Older sections of `CLAUDE.md`, moved here unchanged on 2026-12-23. They describe the state at the date
in each heading and may be outdated. Current rules are in `CLAUDE.md`.

## Repo & environment

**Since 2026-10-02 the project lives on a Mac at `~/Developer/forditva`**
(repo `Concepts151/forditva`). The Windows/D: notes below are historical.
**`main` is the release branch** (`feat/token-server` was merged on
2026-11-02 in PR #2). Build the Play AAB from `main`.

- Repo root: `D:\projects\forditva\forditva` (double-nested; the outer
  `D:\projects\forditva` just wraps it). Git branch: **main**.
- Flutter SDK: `D:\tools\flutter` (not on PATH by default; call the full path).
- JDK 17: `C:\Program Files\Java\jdk-17` (and a Temurin 17 under
  `C:\Program Files\Eclipse Adoptium\`).
- The project lives on the **D: drive**. It has been unmounted at times (e.g.
  after a laptop repair). If `D:\` is missing, the project is unreachable; the
  bundled `.env` can be extracted from a built APK
  (`assets/flutter_assets/.env`) if you need a key while D: is down.

## Build & deploy — READ before building

**Local Android builds fail on this Windows machine** with
`java.io.IOException: Unable to establish loopback connection` (root cause:
`sun.nio.ch.PipeImpl` opens an AF_UNIX socket whose `connect` fails here). The
fix is the JVM property **`jdk.net.unixdomain.tmpdir`** (NOT `java.io.tmpdir`):

```
JAVA_TOOL_OPTIONS="-Djdk.net.unixdomain.tmpdir=C:\jtmp"
GRADLE_OPTS="-Djdk.net.unixdomain.tmpdir=C:\jtmp"
```

set on the build command (create `C:\jtmp` first). Setting it only in
`org.gradle.jvmargs` does NOT work (Gradle filters custom -D from the daemon).
Confirmed working 2026-07-23. Reboot / JDK upgrade / `java.io.tmpdir` overrides
do nothing.

**Because of that, builds run on GitHub Actions** (workflows in
`.github/workflows/`):

- `android-apk.yml` — auto on every push to main. Debug-signed **APK** for
  **sideload testing** (this is what Markus installs). Download the artifact:
  `gh run download <run-id> -n forditva-apk`.
- `android-aab.yml` — **manual** (`workflow_dispatch`). Upload-key-signed
  **.aab** for the **Play Store**. Artifact name `forditva-aab`.
- `ios-testflight.yml` — auto on push. Builds the IPA and uploads to
  **TestFlight** (App Store Connect API key auth).

`android/gradle.properties` pins the JVM to 1536m for the RAM-constrained local
machine; the CI workflows bump it to 4g (Jetifier OOMs at 1536m on the runner).

**Always verify a downloaded APK's signature before sending it to Markus:**
`apksigner verify --print-certs <apk>` and confirm the SHA-256 below.

## Current status (2026-11-02, v1.0.4+86)

Everything of the Token Server round is on `main` (PR #2). Builds go to Play
**internal testing**; the closed test was done before the handover, and the
production release is the next step. Markus has tested the builds through
86 (crop, wallet, Tutor).

- **Credits:** Alex's Token Server v3 wallet, 200 free credits on first start,
  25-character recovery code shown once. Users see "credits", code keeps
  `wiu*` names. Still open with Alex: a test gift code, iOS App Check, the
  Play Integrity daily limit (10,000), switching off the WordPress plugin
  `app-translation-tokens` after the release.
- **AI:** all in the EU, with App Check (Play Integrity on Android). Sideloaded
  release APKs fail every AI call, so testers install from Play; debug builds
  need the debug token registered in Firebase.
- **Tutor:** answer written sentence by sentence ("still writing" note), sentence
  split on the light model, "Shorter answer" button after 20 s (a parallel
  request without thinking), saved answers reused from the Learning history
  (also by sentence), history entries older than 3 months deleted monthly.
- **File page:** Office to PDF conversion with loader, document icons, 14 MB
  limit, language pre-check before long analysis, outline crop that cuts away
  the outside, state kept across Tutor trips, Copy and Share give plain text.
- **Item-by-item log:** `docs/issues/2026-10-28-token-server.md` (items 1 to 39).
- **Releases:** `android-aab.yml` (manual) signs with the upload key
  (`F5:2C:45:91:...:E6:7C:CE`); download the artifact, verify the signer,
  upload to Play. Release notes: 500 characters at most per language.
- **Rules that still hold:** never ship self-written final DE/HU text without
  Markus's correction (drafts are labeled, du/te form); no Co-Authored-By line in
  commits; commit only when told; log every fix in the issues file.
- **Not yet verified on a device (as of build 86):** the 20 s button, the
  3-line crop text, saved answers from the History, plain-text Copy and Share.

## Earlier status (2026-08-08, v1.0.1+69)

Latest verified sideload APK for Markus:
`Downloads\forditva-2026-08-08-de-hu-strings.apk` (v1.0.1+69, package
`hu.wirinungarn.forditva`, debug-key signed, signer SHA-256 verified against
`037e7f9488a7920ad7961494f89c697207f1b71a72ae9b12e8f76a7e2530401c`). iOS +69
build path is the same commit and also succeeded on CI. +69 = Markus's final
German/Hungarian for the two remaining document-conversion strings
(progress states + conversion-failure dialog), replacing the English
fallback. **The document-conversion feature itself still won't work yet**
(Firebase project doesn't exist), see the dedicated section above —
everything else in the app is unaffected and fully functional. One icon
still needed from Markus: a generic document icon (no "PDF" text on it) to
replace the PDF-branded one now shared across all supported file types —
asked, not yet sent.

Note on +68's two commits: `da4c175` added the whole document-conversion
feature; CI then caught a real iOS-only build break (firebase_app_check
needs a higher deployment target than the project's default 12.0), fixed in
`cbd6554` by raising it to 15.0. Both commits are version 1.0.1+68. +69
(this APK) builds on `cbd6554`.

Version history since +58: +59 = icon repositioning + Tutor header
localization (commit `ddb6b5b`); +60 = upload-area text/icons + final
ask-question copy; +61 = text color/size fix after Markus tested +60 on
TestFlight; +62 = ask-question icon made visible in translate mode (it had
been interpret-mode-only, so most users never saw it, but this turned out to
be wrong per +64 below); +63 = explanation-mode icon now distinct from
translate icon, stale result on new upload fixed, per-mode result caching so
toggling translate/explain doesn't re-spend WIU, loaded-PDF toolbar icon + PDF
page-picker German wording (commit `87684cb`); +64 = **reverted +62** — Markus
explicitly wants the ask-question icon shown only in explanation mode
("This question icon must only be shown, when explanation mode is active"),
swapped in his refined question-mark icon asset (sent 2026-07-24, never wired
up until now), added more spacing between the upload-area icons and text;
+65 = Markus tested +64 and confirmed the per-mode icon fix was right, but
flagged a leftover grey circular highlight behind the mode button ("nearly
correct. But NO grey background behind explain button") — dropped it, the
distinct glyph per mode is enough on its own; +66 = ask-question answer was
generated in the app's UI language instead of the selected target language
(_leftLang) — same bug class as the old language-mismatch issues elsewhere in
this file, fixed the same way; also grew the question text field to 3 visible
lines (was 1) so it signals longer questions are welcome; +67 = shrank the
Image page result text (was oversized: flat 24px translate-mode text, up to
50px interpret-mode HTML) and wired up real pinch-to-zoom via raw pointer
tracking, since nothing previously moved `_zoomLevel` off its 1.0 default
(commit `0ccf3bc`); +68 = added the whole document-conversion feature, see
the dedicated section above (commits `da4c175` + `cbd6554`); +69 = Markus's
final German/Hungarian for the two remaining document-conversion strings,
replacing the English fallback.

Note: the iOS TestFlight upload for +62 failed once on a transient Apple
Content Delivery error (500 then 409 "resource currently being updated") —
the IPA itself built fine, a plain re-run of the failed job succeeded. Not a
code issue; if it recurs, just re-run the job.

**Standing rule (Markus, 2026-07-24): never author final DE/HU translations
myself.** Draft proposed copy and send it to Kayode to relay to Markus for
correction before integrating — do not ship self-written German/Hungarian
text directly. EN copy is fine to ship directly; text Markus has already
supplied verbatim is pre-approved.

## This session's work

All shipped to main and built on CI:

1. **PDF page picker (Image page).** `lib/widgets/pdf_page_selector.dart`
   (`PdfPageSelectorDialog`). A **modal** over the dimmed Image page that renders
   each PDF page to a thumbnail with **`pdfx`** (iOS PDFKit / Android
   PdfRenderer, rendered serially — Android can't render pages in parallel), and
   the user ticks pages with a corner checkbox. Assets:
   `assets/png24/black/b_checkbox_checked|empty.png`, `b_arrow_left|right.png`.
   Selected pages collapse to a spec ("1-3,5") fed to the existing Gemini prompt.
   Replaced the old "type a page number" dialog.
2. **"No matching text found" message.** When Gemini returns an empty result
   (found no text in the selected source language) the app now says to check the
   source language, instead of the misleading "image not clear". Note: the test
   PDF Markus reported (`Hungarian-Contemporary-001-009.pdf`) is **English text
   about Hungarian art**, so selecting Hungarian correctly finds nothing — not a
   bug.
3. **+30% translation fee margin.** `lib/services/gemini_cost.dart` — a
   `feeMargin = 1.30` multiplier on the real per-token cost (Markus: stay covered
   on fees even if the estimate runs low). Applies to text + image translation
   (both bill through `geminiWiuCost`); TTS bills separately and did NOT get it.
   Locked in by `test/gemini_cost_test.dart`.
4. **Play Store prep.** New package name + upload signing + `android-aab.yml`
   (see above). AAB build validated on CI.
5. **"Ask about this document" button (Image page).** `lib/widgets/document_question_dialog.dart`
   (`DocumentQuestionDialog`) — a modal with a text field where the user types
   a free-text question about the loaded image/PDF; answered by Gemini from
   the document's own content (`GeminiImageService.askAboutDocument`, reusing
   the same inline_data call as translation). Answered in the app's UI
   language, same convention as the Tutor explanation. New "?" icon
   (`assets/png24/black/b_ask_question.png`, supplied by Markus) added to the
   Image page's bottom icon row, next to the speaker. Costs WIU like image
   translation (same `geminiWiuCost`, including the +30% fee margin).
6. **Ask-question icon repositioning + Tutor header localization (2026-07-24,
   commit `ddb6b5b`).** Markus's exact spec (voice note, 2026-07-23): the icon
   row runs Paste, Share, Zoom, then the mode-switch button; the slot right
   after it holds the ask-question icon (it had been sitting at the very end,
   after the speaker), with the speaker last. Also fixed hardcoded English
   "Key Vocabulary"/"Translation"/"Grammar Explanation" Tutor headers in
   `textpage.dart`, `learning_list.dart`, `document_translation_page.dart` —
   switched to the existing (already-localized) `AppLocalizations` strings,
   already used correctly in `widgets/tutor_dialog.dart`. Conversation-page
   Tutor modal widened (insetPadding 40→16, maxHeight 0.85→0.9), reported as
   too small.
7. **Upload-area text + icons (Image page empty state), 2026-07-24.** Replaced
   the old single-sentence-with-inline-link empty state with Markus's exact
   spec (`upload_area_i18n.json`): three lines — "Take a photo" / "or" /
   "Upload an image or PDF" — first and third lines tappable, matching their
   icon. Camera icon swapped from a generic Material icon to Markus's
   `b_photo.png`; folder-open icon swapped to his new `assets/png24/black/b_pdf.png`.
   Also replaced the "ask about this document" dialog's placeholder strings
   with Markus's exact final DE/EN/HU copy (`document_qa_i18n.json`) — the
   dialog title, hint, button, and error text from item 5 above were English
   placeholders until now.
8. **Upload-area text styling fix, 2026-07-24.** Markus tested +60 on
   TestFlight and found the red 20px text hard to read against the white
   background. Changed to black, 26px (30% larger).

## Open / blocked tasks (from the 17-22 Jul Telegram export)

- **Issue lists live in `docs/issues/`**, one file per feedback round (latest:
  `2026-09-29-markus-demo-video.md`). Keep details there, not here.

- **Forditva → Play Store: BLOCKED on Markus.** He must open the Play Console
  ($25, Personal account, identity verification ~1-2 days), add Kayode's Google
  email as Admin, and send 12 tester emails for the mandatory 14-day closed
  test. Then: build the store listing (German short + long description — Kayode
  drafts), upload the .aab (`android-aab.yml` artifact), content rating +
  data-safety forms, start the closed test. Privacy policy already exists:
  wir-in-ungarn.hu/datenschutz-forditva.
- **wir-in-ungarn scheduling + video-call confirmation email** (regio.is,
  Shahin's WordPress side): finish the scheduler and make the confirmation email
  actually send to the user when Markus schedules a video meeting.
- **URL Shortener** — new project, shortens links to **wiu.hu** (short domain
  for wir-in-ungarn.hu). Python backend (PostgreSQL) + Next.js frontend;
  framework TBD (FastAPI vs Flask). Markus is generating a base with AI;
  review before modifying. Markus, 2026-07-24: **wants Forditva finished
  first** ("I need a working forditva before you can round up it") — don't
  start this until Forditva is in a state Markus considers done.
- **Audio player** — new project for wir-in-ungarn.hu, mentioned 2026-07-24.
  No spec yet beyond "the audio player is also for wir-in-ungarn"; ask Markus
  what it's for before starting.
- **"tudva"** — new project. A discussion platform for the wir-in-ungarn
  community: users post/discuss in their own language (DE/HU/EN) and each sees
  every message translated into their own language in parallel columns; tasks
  get generated out of the discussions. Markus will spec it.
- **TTS fee margin** — the +30% was applied to translation/image only. Ask
  Markus if he wants it on TTS too (one-line change in `gemini_tts_service.dart`).

