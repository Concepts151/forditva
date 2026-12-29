# Forditva — Project Notes for Claude

Working notes for this project, trimmed on 2026-12-23 (version 1.0.5+91).
Older status notes and the Windows setup are in `docs/project-history.md`;
the item-by-item log is in `docs/issues/`.

Working on hálós from this folder? Read `~/Developer/Halos/halos_app/CLAUDE.md`
and `~/Developer/Halos/halos-backend/CLAUDE.md` first; they apply there
instead of the build, signing and status notes below.

## Repo & builds

- Mac, `~/Developer/forditva`, GitHub `Concepts151/forditva`. **`main` is the
  release branch.**
- `android-aab.yml` (manual): upload-key-signed AAB for Play. Verify the signer
  before uploading. Release notes: 500 characters at most per language.
- `android-apk.yml` (every push to main): APK with the old debug key. Sideloaded
  release APKs fail every AI call (App Check), so testers install from Play.
- `ios-testflight.yml` (manual, Xcode 27), `mode`: `check` (default) starts the
  app on a simulator, `sign` builds a signed IPA without sending it, `upload`
  sends it to App Store Connect. One distribution certificate for every build
  (expires 2027-12-29, backup in `.deploy/apple/distribution/`); the workflow
  never creates or revokes certificates.
- Flutter 3.50.4, UIScene and Xcode 27 (required by Apple from April 2027):
  `docs/issues/2026-12-27-flutter-3.50-xcode-27.md`, with the Play dates for
  2027. Next deadline: April, tablets and foldables.
- Keep `flutter_secure_storage` on 10.x (credits wallet) and `google_fonts` on
  6.3.3 (Roboto Condensed).

## Status (2026-12-07, v1.0.5+91)

- iOS 1.0.5 is released (7 Dec). For Android and everything still open, see the
  end of `docs/issues/2026-10-28-token-server.md`.
- Credits: Alex's Token Server v3 wallet. Users see "credits", the code keeps
  `wiu*` names.
- All AI runs in the EU, with App Check.

## Working rules

- Testing: small fix, only the tests for what changed. Before a commit or
  release, `flutter analyze` and the full `flutter test` once. Billing, credits
  and AI calls: check as much as needed.
- Do what was asked. List other work worth doing at the end and leave it alone.
- Commit and push only when told. No Co-Authored-By or Claude line.
- DE/HU texts we write are drafts for Markus (du/te form); say so in the report.
  Text he supplied is approved.
- Servers and services run by Alex or Andy: only look, draft the message, and
  wait for a yes before changing anything.
- Log every fix in `docs/issues/`.

## Signing keys

- **2026-10-02: new sideload key.** Kayode (and his key below) became
  unreachable, so tester APKs from v1.0.1+70 on are signed with
  `.deploy/forditva-sideload.jks`, SHA-256
  `32:B6:75:A1:F3:A7:4E:7E:AC:4C:82:61:05:BF:94:1F:87:C3:ED:C8:28:40:96:2E:4F:CF:AD:3D:F3:65:74:F9`.
  Build with `FORDITVA_DEBUG_KEYSTORE="$PWD/.deploy/forditva-sideload.jks"`;
  details and backup notes in `.deploy/SIDELOAD_SIGNING.md`. Testers had to
  uninstall the old build once (losing local WIU balance). The notes below
  describe the old setup.
- **Debug/sideload key** (all APKs Markus installs): SHA-256
  `037e7f9488a7920ad7961494f89c697207f1b71a72ae9b12e8f76a7e2530401c`. The
  release build type signs with the *debug* key so testers can install updates
  over the top. The real `~/.android/debug.keystore` is stored as GitHub secret
  `ANDROID_DEBUG_KEYSTORE` (base64); `build.gradle.kts` reads
  `FORDITVA_DEBUG_KEYSTORE` to use it on CI. The APK workflow **fails** if the
  built APK's signer != repo variable `ANDROID_SIGNING_SHA256`. Do not let a
  runner-generated key ship: Play Protect blocks it and testers can't update.
- **Play upload key** (the .aab only): **reset 2026-10-21** (Kayode's July
  key `1F:51:...:8F:75` was lost), alias `upload`, SHA-256
  `F5:2C:45:91:9F:D7:C1:BC:1A:2B:C4:A8:7C:83:86:09:F8:B7:B1:36:6E:4D:26:90:9B:98:D0:AE:34:E6:7C:CE`,
  valid from 2026-10-23 20:03. Lives in **`.deploy/`**
  (gitignored: `upload-keystore.jks`, `upload-keystore-password.txt`,
  `PLAY_SIGNING.md`) AND as GitHub secrets `ANDROID_UPLOAD_KEYSTORE`(base64) /
  `_KEYSTORE_PASSWORD` / `_KEY_ALIAS` / `_KEY_PASSWORD`. `build.gradle.kts`
  signs release with it only when `FORDITVA_UPLOAD_KEYSTORE` is set (the AAB
  job); otherwise release still uses the debug key. **`.deploy/` is not in git —
  back it up off-machine. Losing the upload key needs a Play support reset.**
- **Play app signing key** (Google's; Play re-signs the AAB with it, and
  Firebase App Check needs it): SHA-256 `03:FD:44:FE:...:D5:42:E9`.
- iOS signing is fully automated in `ios-testflight.yml` via the App Store
  Connect API key (GitHub secrets `APP_STORE_CONNECT_*`, `APPLE_TEAM_ID`,
  `IOS_BUNDLE_ID`). iOS bundle id: `hu.wirinungarn.forditva2` (2026-11-11;
  `forditva3` belongs to an unreachable old team). **Since 2026-11-20 the
  app is on Markus's team "Markus Messemer", Team ID `R5N248B47Y`**
  (transferred from Linus's team `Q3AJ293VU9`). Individual membership: only
  Markus can open Certificates, IDs & Profiles; we are Admin in App Store
  Connect. The old ASC API key (5N233J5TWP) belongs to Linus's team and no
  longer sees the app; the new team key is G59UX88Y4X (Issuer 8985561c-01c5-4146-83c5-5c70d47b79b7, Admin), in the GitHub secrets since 2026-11-20. ASC API key
  backup in `.deploy/apple/`. `ios-testflight.yml` is manual (`workflow_dispatch`).

## App identifiers

- **Android applicationId: `hu.wirinungarn.forditva`** (changed 2026-07-23 from
  the default `com.example.forditva`, which Play rejects). The internal
  `namespace`/MainActivity package is still `com.example.forditva` (code-only,
  fine). Because the applicationId changed, the +57 build installs as a **fresh
  app** — testers uninstall the old `com.example` build once, then install the
  new one; updates are normal after that.
- iOS bundle id: `hu.wirinungarn.forditva2`.

## Document-conversion feature (Office/text → PDF), 2026-08-05, v1.0.1+68

Gemini's `inline_data` only accepts images and PDF, not DOC/DOCX/XLS/XLSX/
ODT/ODS/TXT. Markus approved converting those formats to PDF via a
self-hosted LibreOffice service first, then feeding the result through the
**existing** PDF path unchanged (page picker, then `_callGemini`). Full
design discussion and Markus's decisions are in the 2026-08 Telegram export;
the short version:

- **Client side (this repo, done):** `lib/image_page.dart`'s file picker now
  accepts doc/docx/xls/xlsx/odt/ods. Non-image/PDF files go through
  `lib/services/document_conversion_service.dart` (`DocumentConversionService.
  convertToPdf`), which POSTs to
  `https://convert.wir-in-ungarn.hu/convert/to-pdf` (constant in the code;
  `CONVERSION_API_BASE_URL` in `.env` overrides it) with a Firebase App Check
  token, then the result flows into the same `PdfPageSelectorDialog` +
  `_processImage` path a directly-uploaded PDF uses. Conversion failure shows
  a dedicated dialog (`conversionFailedTitle`/`Body`), and `_statusText`
  shows "Converting document..." then "Analyzing and translating..." during
  processing (was silent before, just the loader gif).
- **Auth (Markus, 2026-08): explicitly no bundled static API key** ("we
  should not use a bundled static API key... I prefer the properly secure
  solution over the short-lived-token fallback"). Uses Firebase App Check —
  Play Integrity provider on Android, App Attest on iOS — via `main.dart`'s
  `_initFirebaseAppCheck()`. This proves a request comes from a genuine,
  unmodified app install with nothing embedded to extract.
- **Backend (`conversion-service/`, deployed by Andy 2026-10-23):** rewritten
  2026-10-16 from Markus's FastAPI draft (Python + LibreOffice headless in
  Docker), replacing Kayode's Node version. `POST /convert/to-pdf`. Andy's
  proxy adds a rate limit (3 quick requests, then 429) and a 16 MiB body cap.
  Firebase App Check token checked against Google's public JWKS (no
  service account); optional test key only from 127.0.0.1 inside the
  container. Limits (Markus, 2026-10-14): 15 MB upload, 30 MB PDF, 2
  parallel, 90 s. Andy hosts it at `convert.wir-in-ungarn.hu`. See
  `conversion-service/README.md`.
- **Cost:** no separate surcharge — converted files bill through the exact
  same `geminiWiuCost` (+30% margin) as any other PDF, by construction (they
  become a real PDF before Gemini ever sees them).
- **WIU balance note (Markus, 2026-08):** explicitly flagged as a *separate*
  issue to revisit later — the local-only (not server-verified) WIU balance
  is unrelated to this endpoint's auth, App Check protects the conversion
  server from abuse, it does not make WIU spend server-authoritative.

**Status (2026-10-23):** the Firebase project (`forditva-151`), Andy's
deployment and Markus's DE/HU strings are all in place, so the feature is
live from v1.0.1+74. Tested from the Mac with an App Check debug token:
DOCX, XLSX, ODT, ODS and DOC all convert.

## Client & workflow notes

- Markus relays feedback via Telegram text, transcribed **voice notes** (German,
  sometimes English), and **screenshots**. Transcribe voice notes locally with
  whisper.cpp (`~/.cache/whisper`), never in the cloud.
- **Do not overpromise.** Markus has been burned by vague "soon" timelines.
  Give honest, specific status.
- Asset rule (emphatic): resizing his supplied assets is fine, but **never change
  their shape** (flags stay square-with-rounded-corners, never round).

## Writing style

Prose the client sees (messages, commit messages, docs): no em dashes, active
voice, specific, no filler. See the user's global stop-slop rules.
