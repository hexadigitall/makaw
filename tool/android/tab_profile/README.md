# TB1 · regular New Tab profile gate

Measure **`+` → accepted input**, not how quickly an animation ends. These tools do not install an app, drive a private conversation, change device permissions or collect typed text. They are not evidence that a device passed.

## Candidate identity

Use the project’s **D:-only** Flutter/Android shell (including temp, user home, Android config, `PUB_CACHE=D:\develop\pub_cache`, `GRADLE_USER_HOME=D:\develop\.gradle`). The workspace must already have its SDKs and Flutter package config. From `D:\projects\makaw\android`:

```powershell
$flags = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('MAKAW_TB1_TRACE=true'))
.\gradlew.bat --max-workers=1 -Ptb1Gate=true -Ptarget-platform=android-arm64 "-Pdart-defines=$flags" :app:assembleProfile
if ($LASTEXITCODE) { throw 'Profile build failed; do not use an older APK.' }
..\tool\android\tab_profile\verify-apk.ps1
```

The verifier checks variant metadata, the **packaged** application ID `com.hexadigitall.makaw.qa.tb1`, label **Makaw Tab QA**, the marker prefix in the ARM64 AOT image, and APK signature, and prints the SHA-256. The filename is not proof of identity. Use only this verified artifact on an authorized test device. Do not replace production or `com.hexadigitall.makaw.qa.ex1`. Never relax Redmi input/installation security to obtain measurements.

## An owned, repeatable journey

1. Run `node tool/android/tab_profile/fixture.cjs` on the host. It serves only `/original`, `/target` and numeric `/counts` on loopback port 8787. For the selected test phone, use `adb -s <device> reverse tcp:8787 tcp:8787`; remove just that mapping after the run. No personal URLs or accounts are needed.
2. In the QA browser open `http://127.0.0.1:8787/original`, mark the document using its button, and note `/counts` on the host. Open the tab tray and press **regular `+`**. Send a controlled first character **without tapping the address field**. Complete `http://127.0.0.1:8787/target` and submit. Go back to the original tab. The mark must survive; the original GET count must not change; the target gets exactly **one** GET. Counts prove fixture requests, not the number of native views. Also test `+` from a blank tab with an unsent draft: the new field must start empty and accept input.
3. Attach Flutter DevTools to the QA **profile** process and record the Performance timeline including Dart events. Export Chrome/VM trace events for each device/path. Keep cold vs warm, blank vs populated origin, tray vs field `+`, IME already open vs closed, and each device separate. Use at least **30** trials per device/path; include dropped-input or incomplete attempts in the report. No automation permission? Use an authorized QA handset/harness or record the blocker; timing a human's reaction is not a latency benchmark.
4. From the repo root: `node tool/android/tab_profile/summarize.cjs <trace.json> [additional-same-condition-traces.json ...]`. It accepts a raw event array or `{ "traceEvents": [...] }`, reports counts/median/nearest-rank p95 in ms, and does not echo arbitrary payloads. A zero-sample report or allocation without/before submit is not a pass. Investigate truncated captures and missing marks; do not pool conditions to reach 30. Keep raw traces private under `build/tb1_qa/`; share aggregate results and the build hash.

| Marker | Meaning and limits |
|---|---|
| `create`, `editableFrame`, `firstEdit` | The `+` action reached tab creation; first Flutter post-frame callback with the editable surface; first nonempty edit actually delivered to that field. `create` is **not** pointer-down; `editableFrame` is **not** a presented pixel. Record the controlled input schedule and also check the accepted character. |
| `imeAlreadyVisible`, `imeInset` | Separate a keyboard already visible at `+` from the first positive window inset. Neither proves an IME animation finished. |
| `submit`, `viewRequested`, `viewAttached`, `pageCommitVisible` | Regular landing submitted; platform-view widget requested; controller delivered; first non-blank engine page-commit-visible callback where supported. These are not network time, native allocation CPU time or first contentful paint. |

The `Makaw.TB1.*` events contain an in-process sample number only. They start for explicit **regular** New Tab commands and are off outside the opt-in profile build. These markers do not cover the close gesture. Correlate Android input, frame presentation/jank, IME and WebView events via a system trace on an owned fixture; measure X/swipe final-close separately in both profiles. Verify the actual visible destination and engine instance count, and compare like-for-like with a baseline before reporting a speedup. Gate: proposed warm p95 **<100 ms first visible feedback / <200 ms usable landing**, zero lost first characters, unintended loads or private artifacts. Desktop needs separate packaged Ctrl+T/W and **explicit Ctrl+L / Alt+D** with native webview focus; widget tests cannot qualify WebView2 or a Linux engine.
