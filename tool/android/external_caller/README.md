# Android EX1: verify final Back returns to the caller

The **EX1 caller fixture** is a separate Android app, not the viewer. Its screen represents a conversation with a draft. **Nothing opens automatically**: tap **View fixture txt** when instructed. The actual viewer is a second install labeled **Makaw EX1 QA**. Do not select the existing **Makaw** app to test an uninstalled candidate. The revised fixture defaults to TXT, shows whether its viewer is installed, and refuses to launch a normal test without a matching QA handler. Its chooser omits the other Makaw build; the attachment VIEW itself is still implicit. The original fixture used for the Nov 29 production reproduction did not have these safeguards.

## Prepare two test APKs

Use an approved, unlocked device, JDK 17 / Android SDK 36, and the project’s D: cache/temp settings (`PUB_CACHE=D:\develop\pub_cache`, `GRADLE_USER_HOME=D:\develop\.gradle`). From the repo root, with dependencies available:

```powershell
.\android\gradlew.bat -p tool\android\external_caller assembleDebug
.\android\gradlew.bat -p android -Pex1Gate=true -Ptarget-platform=android-arm64 :app:assembleDebug
```

- Fixture: `tool/android/external_caller/build/outputs/apk/debug/external-caller-fixture-debug.apk`, ID `dev.makaw.qa.caller`. The fixture has no storage/network/messaging permission. Its non-exported provider serves generated samples with a per-URI read grant. It also supports choosing **one owned sample** via Android’s document picker.
- Viewer: use the fresh successful build’s `build/app/outputs/apk/debug/output-metadata.json` to locate the APK. **Require** `applicationId=com.hexadigitall.makaw.qa.ex1`, label `Makaw EX1 QA`, ARM64 support and `ExternalFileActivity` in the **packaged** manifest. Record SHA-256 of both files. A filename, an old APK, or resolving a MIME is not sign-off. `-Pex1Gate=true` changes only the debug install identity; this is not the signed release candidate.
- Check current user/package presence and install each missing APK explicitly with `adb -s SERIAL install --user USER APK`. Do not use `-r` on pre-existing installations, grant storage permissions, change app defaults, unlock remotely or change USB security. On Redmi the owner may need to **tap Install separately for each APK**. Stop on denial. Do not uninstall production Makaw or discard any real workspace.

## First, a real round trip

1. Put platform-tools on `PATH`. In PowerShell set `$serial` to the chosen test device. Run `node tool/android/external_caller/check-return.cjs $serial txt button`. This opens a fresh task for **only the synthetic caller** (without clearing earlier tasks), checks its marker/draft, taps the fixture button, and selects the distinct QA label in the **unscoped system chooser**. If the handset does not allow ADB input, use `node tool/android/external_caller/check-return.cjs $serial txt button --hands-on` and perform each prompted step on the handset. Do not change security settings. The observer cannot attest which physical gesture a human used; record that separately.
2. On the phone: **View fixture txt → Makaw EX1 QA → read `EX1 synthetic harbour timetable — txt` → Back**. For the nested case open **Reader Options**, Back once to the text, then Back to the caller. The same conversation, draft and Android task should resume. No Makaw Home/Library or device Home in between; no extra viewer-root task in Recents. An unrelated, already-open Makaw workspace must stay intact.
3. To **only test the fixture**, run `node tool/android/external_caller/check-return.cjs $serial txt chooser-only` (optionally append `--hands-on`). Cancel the chooser with Back. This **never tests the Makaw viewer**. A shell-launched VIEW intent is not an alternative: the shell has no conversation or draft to resume.

### Built-in cases and evidence

| Sample ID | What to verify |
|---|---|
| `txt`, `txt2` | Identical display names, **different text suffixes**. Compare actual content, not the title. |
| `rtf`, `text-rtf` | Real RTF, `application/rtf` and `text/rtf`; verify marker in the document body. |
| `pdf`, `bad-pdf` | Generated one-page PDF with visible marker; intentionally invalid PDF must show a closeable error. A page count is parser evidence, not visual verification. |
| `png`, `svg` | Cyan square and cyan circle respectively. Title-only automation verifies navigation, **not** rendering. |
| `wav` | Ten seconds of silent PCM. Check position advances and playback stops on exit. An enabled control is **not** decoded-audio evidence. |

Use `toolbar` instead of `button` for the labeled toolbar Back. Runner assumes English control labels, checks foreground before input and does not write screenshots, UI XML, chats, serials or unredacted task IDs. It stops rather than choosing production Makaw or guessing a coordinate. `node --test tool/android/external_caller/check-return.test.cjs` tests its parsers/guards on the host only.

## Real WhatsApp check without the fixture

On an owner-approved Redmi with **WhatsApp already foreground** and the **verified QA viewer already installed**, run `node tool/android/external_caller/observe-whatsapp.cjs $serial`. This only observes OS activity/task state. It never starts WhatsApp, sends input, reads accessibility text, takes screenshots or saves a filename/URI. It stops immediately if the patched PDF handler is absent. The owner opens one **downloaded document tile**, not an HTTPS link to a document (that normally invokes a browser), and chooses **Makaw EX1 QA** if asked, verifies an actual page, then presses Back. The observer compares the originating WhatsApp activity instance and task and checks Recents. Foreground polling cannot establish page contents, the precise chat/draft or a physical gesture: record the owner’s visual confirmation separately. A missing candidate, production selection, second chooser, launcher detour or timeout is not a pass.

## Before closing the gate

- On **both TECNO CG8h and Redmi 14C**, repeat cold and with an independent warm QA Studio buffer or browser tab. Cover PDF, EPUB, DOC, DOCX, ODT, both RTF MIME types, TXT, raster/SVG, audio and video. Use valid owned files for formats without built-in samples. Repeat toolbar, system button and physical gesture Back; internal Home/Explorer opens and the music notification are separate control cases.
- Check repeated delivery from the same task, rotation/recreation, Back during slow preparation, corrupt data, expired grants, and caller gone/new-task fallback. Check that temporary playback stops without discarding workspace state. Repeat from Files and, with owner consent, a **test** conversation/attachment in another app. Do not inspect private chats or the user’s file library.
- Record candidate hash, device/API, fixture MIME, flags, Back method, actual screen, same/different task/draft and Recents; distinguish **chooser preflight**, **navigation**, **content** and **release sign-off**. On a **clean, authorized signed-candidate device only**, start the revised fixture with `adb -s SERIAL shell am start -n dev.makaw.qa.caller/.CallerActivity --ez signedCandidate true --es sample txt` to select the verified signed Makaw instead of the side-by-side QA build. Repeat from ordinary Files/messaging without any chooser exclusions. Repeat on the signed candidate in an authorized clean test environment; side-by-side debug results are not release signing or performance evidence. See [sprint tracker](../../../SPRINT_TRACKER.md#video-tabs-external-queue).
