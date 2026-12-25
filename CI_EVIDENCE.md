# CI and Verification Evidence

**Recorded:** 2026-12-24  
**Owner:** Hexadigitall  
**Environment:** Windows 11 development host, Flutter 3.44.4 (stable), Dart 3.12.2, Node.js v24.14.0

## Workflow coverage

| Workflow | Trigger | Checks |
| --- | --- | --- |
| `.github/workflows/test.yml` | Push to `main`, pull requests, manual dispatch | `flutter pub get`, `flutter analyze --no-pub --no-fatal-infos`, repository policy tests, full Flutter suite, Node QA fixture tests |
| `.github/workflows/build-android.yml` | `v*` tags, manual dispatch | Split APK/AAB release build, optional Models QA build, tagged release assets |
| `.github/workflows/build-windows-native.yml` | `windows-v*` tags, manual dispatch | Locked .NET restore, WinUI 3 publish, portable ZIP/MSIX packaging, tagged release assets |
| `.github/workflows/build-linux.yml`, `build-macos.yml`, `build-windows.yml` | Manual dispatch | Legacy Flutter desktop comparison builds |

## Local verification on 2026-12-24

| Command | Result |
| --- | --- |
| `flutter pub get --offline` | Dependencies resolved successfully |
| `flutter analyze --no-pub --no-fatal-infos` | Exit 0; 0 errors, 0 warnings (929 informational lints) |
| `flutter test --no-pub test/architecture/repository_policy_test.dart` | 8/8 passed |
| `flutter test --no-pub --concurrency=1` | 326/326 passed |
| `flutter test --no-pub test/features/browser/browser_tool_back_test.dart` | 10/10 passed (updated stale `Images` label expectation to `Iris`) |
| `node --test tool/android/browser_reliability/fixture.test.cjs tool/android/tab_profile/fixture.test.cjs tool/android/tab_profile/summarize.test.cjs` | 8/8 passed |

## Repository policy tests

`test/architecture/repository_policy_test.dart` verifies:

- The proprietary ownership notice exists and names Hexadigitall.
- README documents architecture, testing, CI evidence and ownership.
- Package metadata identifies Hexadigitall and marks the project `UNLICENSED`.
- Root logs, build dumps and release JSON dumps are absent.
- Local agent-tool and coordination files are excluded from version control.
- Root documentation does not attribute work to AI agent identities.
- The five core feature areas exist.
- Domain layers do not import Flutter UI libraries.

## Secret audit

- **Current tracked tree:** No live API keys, tokens, private keys or signing passwords found. Matches were test placeholders and build-script property reads (`storePassword`/`keyPassword` loaded from an ignored local file).
- **Git history (all refs):** No live credentials or signing material found. Matches were synthetic test values and Gradle property lookups.
- **Local ignored files:** `android/key.properties` and `android/app/makaw-release.jks` exist on the development machine and are ignored by `android/.gitignore`; they are not tracked and do not appear in history. Keep them local and backed up outside the repository.
