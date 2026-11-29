# Sprint 14 · Models candidate qualification

This slice can discover and import **one GGUF file**, remember its managed copy in SQLite, verify it and uninstall the copy. It does not run a model or agent. Do not sign off a platform from the host test below.

## Reproduce the opt-in real-file test

Use the project’s D:-backed Flutter environment on this workstation (including `TEMP`, `TMP`, SDK homes, `PUB_CACHE=D:\develop\pub_cache` and `GRADLE_USER_HOME=D:\develop\.gradle`). Use an isolated checkout at the candidate revision. The normal suite is offline and uses synthetic fixtures; this separate test deliberately **fails** if its pinned input is missing or wrong. Do not commit the downloaded binary.

```powershell
$dir = (New-Item -Type Directory -Force build/s14_qa/fixtures).FullName
$env:MAKAW_QA_GGUF = Join-Path $dir 'stories260K.gguf'
$sha = '047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b'
if (!(Test-Path -LiteralPath $env:MAKAW_QA_GGUF)) {
    Invoke-WebRequest 'https://huggingface.co/ggml-org/tiny-llamas/resolve/99dd1a73db5a37100bd4ae633f4cfce6560e1567/stories260K.gguf' -OutFile $env:MAKAW_QA_GGUF
}
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $env:MAKAW_QA_GGUF).Hash -ne $sha) { throw 'Wrong fixture; stop.' }
flutter test --no-pub --reporter expanded tool/qa/model_lifecycle_real_test.dart
```

Publisher metadata: [`ggml-org/tiny-llamas` at `99dd1a73…`, with LFS digests](https://huggingface.co/api/models/ggml-org/tiny-llamas/revision/99dd1a73db5a37100bd4ae633f4cfce6560e1567?blobs=true). Expected size **1,185,376 bytes**. No token or execution is required. The host gate reads this file, creates a disposable source and registry, migrates the test DB from v5 to v6, imports, reopens, verifies, removes only the registered copy and checks both originals, an unrelated managed-directory file and pre-existing history. It does not use the user's database, simulate process death or verify a live catalog download in Makaw.

## Build the isolated Android QA artifact

For a reviewed **branch**, dispatch `build-android.yml` with `include_models_qa=true`. Normal builds and release tags do not opt in. The separate `makaw-models-qa-arm64` artifact must contain the profile APK and an identity record at the dispatched commit. It is **not** the release split APK or an inference build. Locally on Windows, with the D:-only SDK shell and existing Gradle configuration, run `android/gradlew.bat -p android -PmodelsGate=true -Ptarget-platform=android-arm64 :app:assembleProfile`, then `./tool/qa/verify-models-apk.ps1`. The verifier requires `com.hexadigitall.makaw.qa.models` / **Makaw Models QA**, a packaged ARM64 application and a valid APK signature. Compare SHA-256 to the recorded artifact before installing. Never substitute another APK, bypass an install prompt or overwrite an existing production/EX1/TB1 package.

## Updating the owner’s regular Android app

An isolated QA build answers a feature question. A daily-use update is a **different deliverable**: the owner’s existing **Makaw** icon must run the new code, without an uninstall, permission reset or another app ID.

1. Dispatch `build-android.yml` on the **cumulative revision** with `include_models_qa=false`. Record the run link and SHA. A normal app ID on an old or partial branch is still the wrong deliverable.
2. Require green CI. Download `makaw-apks` for that run, check the Actions archive digest, and use `aapt dump badging` to select the APK for the phone’s ABI. Require package `com.hexadigitall.makaw`, label `Makaw`, the expected visible version and a **packaged** versionCode higher than the installed one. The ARM64 split code is not the plain `pubspec.yaml` build number. Check the packaged attachment manifest as below.
3. For each explicitly authorized device, use the installed base APK to compare signing certificates with `apksigner verify --print-certs`. Record original UID, first-install time and version. Stop on any mismatch. Announce the Redmi install before its approval prompt, then use one ordinary `adb -s SERIAL install -r APK`. Never uninstall, clear data, downgrade, change default handlers, grant permissions or retry after refusal. Leave QA installs alone.
4. Recheck the installed base digest against the CI APK, regular-app version/UID/first-install time, attachment handler and native startup. Give the owner the exact download, ABI and version. Record **installation** separately from **feature acceptance**. An owner-authorized daily-use upgrade does not replace clean-device qualification for a public release; do not drive the owner’s private apps or inspect their files for that gate.

## Native promotion checklist (record separately on each target)

- Record candidate SHA, artifact digest, package/OS and whether the install is disposable. Never install an unqualified production-ID build over the owner's existing Makaw. The TB1 and EX1 packages do **not** qualify this candidate.
- **Before promoting Android:** Models #113 was branched without EX1. The owner confirms media loads after permissions, but external Back behaves like production. Use an integrated SHA, and validate the actual APK, not the source manifest. With Android SDK `apkanalyzer` and Python 3: `apkanalyzer manifest print <candidate.apk> | python tool/qa/check_attachment_manifest.py --package <expected-application-id>`. Require exit 0 on each APK to be shipped/tested and compare its SHA-256 with CI. The EX1 artifact passes this declaration check; Models #113 is an expected negative control. The cumulative release workflow runs this preflight on each split; it is not a navigation test. Follow with an independent caller/Files round trip on both phones (cold and warm), final Back to the same caller, and preservation of the original video/Terminal. Qualify the signed production-ID artifact only on an authorized clean test install.
- On Redmi and TECNO, use an authorized isolated install with the public fixture. In Terminal → Developer Ecosystem → Models, import the known local file or select the exact public variant; confirm source and managed copy are distinct. Verify, background/resume, fully close/reopen the app, then uninstall. Confirm original bytes and unrelated files are unchanged. Record Android scoped-storage failures rather than granting broad access to make a test pass.
- On packaged Windows use a test account with **both** Documents and LocalAppData on D: on this workstation; setting shell `USERPROFILE` alone does not move Windows Known Folders. Test keyboard and pointer, registry after restart, verified uninstall and unchanged source. Do not run the app against a personal profile.
- Exercise cancel, offline catalog, insufficient storage and interruption on disposable data; inspect for abandoned `.part`/`.lock`, orphaned final copies, or disagreement with the registry. Use a quota/fault fixture, not a filled personal disk. Distinguish unit coverage from recovery after real process death. Record expected/actual results and leave the release open if recovery or source preservation fails.
