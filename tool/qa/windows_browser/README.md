# WD3A-NAV — native Windows Browser preview

**Makaw Browser QA** is a separate association-free WinUI development registration, not the earlier **Makaw WebView2 QA** engine experiment. This preview has a working tab strip, address/search, Back, Forward and Reload in the native Makaw frame. It shares the look of Home and Documents without sharing their QA database or changing default handlers. The tab strip is limited to eight regular tabs; switching workspaces keeps this window's tabs, closing the app does not restore them. The WebView2 profile is durable within this disposable QA profile, so this is **not** a private session. Avoid credentials or personal sites on the preview.

## Try it on the Windows laptop

Open **Makaw Browser QA** from Start, not **Makaw Desktop QA** or **Makaw WebView2 QA**. It starts on **New Tab**. Enter a trusted HTTPS address, or use the included fixture on loopback. Unencrypted HTTP is limited to loopback; submitting search terms sends them to Google. Downloads, pop-ups, site permission prompts and external-app launches are deliberately not available in this slice. History/Bookmarks/Find, restart restore, private browsing, Shield, Vault and Assistant are separate [WD3A tasks](../../../WINDOWS_TOOL_DELIVERY.md#wd3a-browser).

For the owned fixture, start this in a PowerShell terminal (fresh directory; keep that terminal open):

```powershell
$fixture = New-Item -ItemType Directory -Path 'D:\Makaw-QA\WD3A-browser-operator-pages'
py.exe -3 -I -B .\tool\qa\windows_browser\browser_fixture.py $fixture.FullName
```

In a second terminal, read `Get-Content D:\Makaw-QA\WD3A-browser-operator-pages\fixture.json`. In Makaw enter the origin and `/alpha`. Try Reload (the numbered title should change), `/redirect` (address ends in `/beta`), `+` and `/gamma`, switching tabs, Back and Forward in the first tab, and closing the second tab. `/missing` provides the 404 recovery state. Use **Home → Browser** to check the same tab is retained, then close the preview normally. Stop only the fixture terminal with Ctrl+C.

### Physical design and input check (not covered by UI Automation)

At **700 / 1280 / 1600 logical px**, the sidebar should show icons at narrow width and labels when expanded. Tabs and the navigation/address row stay above one page surface. Error text is above the page, not hidden behind the WebView. At 150%+ and larger text check truncation/scrolling, page focus and the tab close button. Try keyboard-only and pointer separately (`Ctrl+4`, `Ctrl+T`, `Ctrl+L`, Enter, `Alt+Left/Right`, `Ctrl+R`, `Ctrl+W`, native tab focus and close buttons). Exercise key handoff with the address field **and web content** focused; do not infer WebView-to-host accelerator interception from an address-field pass. Record real Narrator traversal from the tabs to address/Go, page content, errors and back to the rail. Add mixed-DPI and Snap to the Windows acceptance record. Report behavior, width/scale, input route and package digest; don't label this full AC8 or accessibility acceptance.

## Reproduce the installed workflow

Use PowerShell 7.3+, Windows Developer Mode and matching D: cache/temp locations. The packaged QA application owns no file associations or protocols. Preview registration refuses to replace an existing identity; if needed, review and close the existing **Browser QA** and unregister only that exact development identity before changing stages.

```powershell
.\desktop\windows\Build-QA.ps1 -BrowserPreview -TempDirectory 'D:\Makaw-QA\tmp' `
    -OutputDirectory 'D:\Makaw-QA\WD3A-browser-preview-next'
.\tool\qa\windows_browser\Register-BrowserPreview.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD3A-browser-preview-next' `
    -OperatorProfile 'D:\Makaw-QA\WD3A-browser-operator-next\profile'
.\tool\qa\windows_browser\Test-InstalledBrowser.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD3A-browser-preview-next' `
    -RunDirectory 'D:\Makaw-QA\WD3A-browser-proof-next'
```

The harness scopes activation and UIA to the registered native window, navigates only to its owned local fixture, checks origin requests and normal engine teardown, restores the operator profile marker, and verifies other registrations/PDF handlers did not change. It never injects global input, changes a default or signs a package. `BrowserAddress.Tests.csproj` builds the exact address parser without an engine or network: use the pinned .NET SDK with `--artifacts-path` and `-o` on D:, then run `BrowserAddress.Tests.dll`. [Sprint evidence](../../../SPRINT_TRACKER.md#wd3a-browser-preview) is separate from production acceptance.


<a id="session-preview"></a>

## WD3A-SESSION — try restart restore on the installed Windows preview

Open **Makaw Browser Session QA** from Start (not **Makaw Browser QA**, which only keeps tabs while its window is open). Use the loopback fixture above with a **fresh** D: directory and add `--ledger` if you want the fixture's independent request log. Keep that fixture running across the app close/reopen so the port does not change.

1. In the preview, open `/alpha` and `/gamma` in separate tabs. Leave Gamma selected; quit the preview normally.
2. Reopen the same Start entry. The preview should select and load Gamma. The still-open Alpha tab should request its page only when selected. Check `requests.jsonl` if logging was enabled.
3. Close the Alpha tab, close and reopen the app again; Alpha should not return. Do not use private data or attempt to corrupt the operator's profile. URLs with a query or fragment leave a blank tab on restore in this preview; this is not engine history, scroll or private-window restoration.

Use the existing association-free stage to run the scripted proof; close the preview first and use a new receipt directory. This temporarily selects a disposable profile and restores the operator marker in cleanup. It does not build, register or change defaults.

```powershell
.\tool\qa\windows_browser\Test-InstalledBrowserSession.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD3A-session-preview-001' `
    -RunDirectory 'D:\Makaw-QA\WD3A-session-proof-next'
```

The [sprint receipt](../../../SPRINT_TRACKER.md#wd3a-session-preview) records the same-package **7/7** scripted pass, including missing/corrupt/locked session recovery, separate Reader data and normal exit. Physical input, Narrator, mixed DPI and signed-release evidence are not implied.

<a id="downloads-preview"></a>

## WD3A-DOWNLOADS — try an actual save in native Browser

Open **Makaw Browser Downloads QA** in Start to try with the owned fixture. The current `0.1.9.0` registration (`preview-014`) passed the full 13/13 ordinary installed workflow (approval, byte-exact saving, interruption recovery, tab close, app close and same-profile relaunch). See the [installed receipt](../../../SPRINT_TRACKER.md#wd3a-downloads-preview).

1. In PowerShell, start the owned fixture and create a separate empty output folder. Keep the fixture running while testing:

   ```powershell
   $fixture = New-Item -ItemType Directory -Path 'D:\Makaw-QA\WD3A-downloads-operator-pages'
   New-Item -ItemType Directory -Path 'D:\Makaw-QA\WD3A-downloads-operator-output'
   py.exe -3 -I -B .\tool\qa\windows_browser\browser_fixture.py $fixture.FullName --ledger
   ```

2. Read `D:/Makaw-QA/WD3A-downloads-operator-pages/fixture.json` from another terminal. Enter the origin plus `downloads` in the preview, and choose **Known attachment**. The response waits at its headers. Open **Downloads** (toolbar, Browser menu or `Ctrl+J`) to approve it; the site cannot open the picker.
3. Select the row, choose **Choose save folder…**, and select the empty output folder. Expect **Saved**, 28 bytes and `makaw-browser-fixture.txt`. Choosing the same folder for a new request with that name cannot replace it. Choose a fresh folder if retrying.
4. Try **Slow attachment** with a new empty folder: watch the native counter change and choose **Cancel download**. The incomplete transfer must not appear under its final name. The interrupted fixture deliberately sends fewer bytes than promised and must fail without publishing the file. Press **Back to page** to return to the original content.

The list is for this window. Closing the source tab or app cancels waiting and ongoing transfers. No resume, durable history, Open/Show in Explorer or private-window saving is in this build. For the exact installed-path automation, close the preview, pass the stage from the [current receipt](../../../SPRINT_TRACKER.md#wd3a-downloads-preview) and choose a new D: run directory:

```powershell
.\tool\qa\windows_browser\Test-InstalledBrowserDownloads.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD3A-downloads-preview-014' `
    -RunDirectory 'D:\Makaw-QA\WD3A-downloads-proof-next'
```

The script passes only synthetic paths to the exact foreground Windows picker. It records the response fixture's socket writes and measures any pre-approval staging with open file handles, since directory listings can be stale. It restores the operator profile marker and checks other registrations and PDF defaults. For diagnosis only, `-TraceNativeFault` uses the Windows SDK debugger on the exact test process after the interruption check; its receipts do not qualify an ordinary run. [Per-tool plan](../../../WINDOWS_TOOL_DELIVERY.md#wd3a-downloads-design).
