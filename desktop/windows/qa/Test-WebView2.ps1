[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ArtifactDirectory,
    [Parameter(Mandatory)] [string]$RunDirectory
)

$ErrorActionPreference = 'Stop'
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ([IO.Path]::GetPathRoot($run) -ine 'D:\' -or [IO.Path]::GetPathRoot($stage) -ine 'D:\' -or
    !(Test-Path -LiteralPath (Split-Path -Parent $run) -PathType Container) -or (Test-Path -LiteralPath $run)) {
    throw 'Use a fresh run directory on D: with an existing parent.'
}
$env:TEMP = 'D:\Makaw-QA\temp'
$env:TMP = $env:TEMP
$app = Join-Path $stage 'app'
$exe = Join-Path $app 'Makaw.Desktop.exe'
$dll = Join-Path $app 'Makaw.Desktop.dll'
$build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
foreach ($pair in @(@($exe, $build.exeSha256), @($dll, $build.applicationSha256), @($build.package, $build.msixSha256))) {
    if ((Get-FileHash -LiteralPath $pair[0]).Hash -ine $pair[1]) { throw "Artifact digest mismatch: $($pair[0])" }
}

$packageName = 'Hexadigitall.Makaw.DesktopWebView2QA'
$package = Get-AppxPackage -Name $packageName
if (!$package) {
    Add-AppxPackage -Register (Join-Path $app 'AppxManifest.xml')
    $package = Get-AppxPackage -Name $packageName
}
if (!$package -or $package.InstallLocation -ine $app -or !$package.IsDevelopmentMode) {
    throw 'Expected the WebView2 QA identity from this exact stage. Do not replace a different installation.'
}
if (Get-Process -Name 'Makaw.Desktop' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $exe }) {
    throw 'Close the staged WebView2 QA app before starting the proof.'
}
if (!('Makaw.QA.NativeProbe' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'NativeProbe.cs') }

$profile = Join-Path $run 'profile'
[void][IO.Directory]::CreateDirectory($profile)
[IO.File]::WriteAllText((Join-Path $app 'qa-profile.txt'), $profile)
$fixtureSource = Join-Path $run 'fixture-source.bin'
$fixturePath = Join-Path $run 'fixture.json'
$userData = Join-Path $profile 'webview2-data'
$started = Get-Date
$record = [ordered]@{
    packageName = $package.PackageFullName; registeredFrom = $app; deployment = 'loose MSIX development registration'
    sourceCommit = $build.sourceCommit; msixSha256 = $build.msixSha256; exeSha256 = $build.exeSha256
    applicationSha256 = $build.applicationSha256; harnessSha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash.ToLowerInvariant()
    osVersion = [Environment]::OSVersion.Version.ToString(); startedAt = $started.ToString('o'); profile = $profile
    cycles = @(); passed = $false
}

function Invoke-Cycle([string]$Scenario) {
    $cycle = [ordered]@{ scenario = $Scenario; passed = $false }
    $record.cycles += $cycle
    $readyPath = Join-Path $profile "webview2-$Scenario-ready.json"
    $resultPath = Join-Path $profile "webview2-$Scenario-result.json"
    $invalidPath = Join-Path $profile 'webview2-invalid-result.json'
    $plan = @{ origin = $fixture.origin; sha256 = $fixture.sha256; scenario = $Scenario } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $profile 'webview2-plan.json'), $plan)
    $p = $null
    $engine = @()
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $appPid = [Makaw.QA.NativeProbe]::Launch($package.PackageFamilyName + '!Makaw', '--qa-webview2')
        $cycle.appPid = $appPid
        $p = Get-Process -Id $appPid
        $null = $p.Handle
        do {
            $p.Refresh()
            if ($p.HasExited) { throw "WebView2 QA app exited early with code $($p.ExitCode)" }
            foreach ($errorPath in @($invalidPath, $resultPath)) {
                if (Test-Path -LiteralPath $errorPath) {
                    $failure = Get-Content -LiteralPath $errorPath -Raw | ConvertFrom-Json
                    throw "Probe did not reach the close checkpoint: $($failure.error)"
                }
            }
            $window = $p.MainWindowHandle
            if ($window -ne 0 -and (Test-Path -LiteralPath $readyPath)) { break }
            Start-Sleep -Milliseconds 100
        } while ($watch.Elapsed.TotalSeconds -lt 45)
        if ($p.Path -ine $exe -or $window -eq 0 -or !(Test-Path -LiteralPath $readyPath)) {
            throw 'The exact package did not reach the live WebView2 checkpoint.'
        }
        $cycle.activateToReadyMs = $watch.ElapsedMilliseconds
        $ready = Get-Content -LiteralPath $readyPath -Raw | ConvertFrom-Json
        if ($ready.appPid -ne $appPid -or $ready.scenario -ne $Scenario -or $ready.userDataFolder -ine $userData -or
            $ready.origin -ne $fixture.origin -or $ready.regularIsInPrivate -ne $false -or $ready.privateIsInPrivate -ne $true) {
            throw 'Checkpoint is not from the exact app or did not use the expected origin/profile modes.'
        }
        foreach ($entry in $ready.engineProcesses) {
            $candidate = Get-Process -Id $entry.pid -ErrorAction SilentlyContinue
            if (!$candidate) { continue }
            try {
                $null = $candidate.Handle
                if ($candidate.HasExited -or $candidate.ProcessName -ine 'msedgewebview2') { continue }
                $engine += $candidate
                $candidate = $null
            } finally { if ($candidate) { $candidate.Dispose() } }
        }
        $cycle.enginePidsAliveBeforeClose = @($engine | ForEach-Object Id)
        if ($ready.browserPid -notin $cycle.enginePidsAliveBeforeClose -or
            !($ready.engineProcesses | Where-Object { $_.kind -eq 'Renderer' -and $_.pid -in $cycle.enginePidsAliveBeforeClose })) {
            throw 'The WebView2 browser and renderer were not active before window close.'
        }
        $watch.Restart()
        if (![Makaw.QA.NativeProbe]::Close($window) -or !$p.WaitForExit(23000)) {
            throw 'The exact app window did not exit after a normal WM_CLOSE.'
        }
        $cycle.closeToAppExitMs = $watch.ElapsedMilliseconds
        $cycle.appExitCode = $p.ExitCode
        if ($p.ExitCode -ne 0) { throw "QA app exited with code $($p.ExitCode)" }
        foreach ($child in $engine) {
            if (!$child.WaitForExit(3000)) { throw "Owned WebView2 PID $($child.Id) survived window close." }
        }
        $residual = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='msedgewebview2.exe'" | Where-Object {
            $_.CommandLine -and $_.CommandLine.IndexOf($userData, [StringComparison]::OrdinalIgnoreCase) -ge 0
        } | ForEach-Object ProcessId)
        $cycle.remainingFixtureEnginePids = $residual
        if ($residual.Count) { throw 'A WebView2 process still points at the disposable user-data folder.' }
        $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
        $cycle.applicationTrace = $result
        if (!$result.passed -or $result.engineExitKind -ne 'Normal' -or $result.exitedBrowserPid -ne $ready.browserPid) {
            throw "Application-side close did not pass: $($result.closeError) $($result.error)"
        }
        $cycle.passed = $true
        return $result
    } finally {
        if ($p -and !$p.HasExited -and $p.Path -ieq $exe -and $p.MainWindowHandle -ne 0) {
            [void][Makaw.QA.NativeProbe]::Close($p.MainWindowHandle)
            [void]$p.WaitForExit(23000)
        }
        if ($p) { $p.Dispose() }
        foreach ($child in $engine) { $child.Dispose() }
    }
}

$server = $null
try {
    $python = & py.exe -3 -I -B -c 'import sys; print(sys.executable)'
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $python -PathType Leaf)) { throw 'Python 3 is required for the fixture.' }
    $serverScript = Join-Path $PSScriptRoot 'webview2_fixture.py'
    $server = Start-Process -WindowStyle Hidden -PassThru -FilePath $python -ArgumentList @('-I','-B',('"{0}"' -f $serverScript),('"{0}"' -f $run)) `
        -RedirectStandardOutput (Join-Path $run 'fixture-stdout.log') -RedirectStandardError (Join-Path $run 'fixture-http.log')
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (!(Test-Path -LiteralPath $fixturePath)) {
        if ($server.HasExited -or $watch.Elapsed.TotalSeconds -gt 10) { throw 'Loopback fixture did not start.' }
        Start-Sleep -Milliseconds 50
    }
    $fixture = Get-Content -LiteralPath $fixturePath -Raw | ConvertFrom-Json
    if ($fixture.pid -ne $server.Id -or $fixture.origin -notmatch '^http://127\.0\.0\.1:\d+/$' -or
        (Get-Item -LiteralPath $fixtureSource).Length -ne $fixture.size -or
        (Get-FileHash -LiteralPath $fixtureSource).Hash -ine $fixture.sha256) { throw 'Invalid fixture provenance.' }
    $record.fixture = $fixture
    $seed = Invoke-Cycle 'seed'
    $reopen = Invoke-Cycle 'reopen'
    if ($seed.appPid -eq $reopen.appPid -or $seed.browserPid -eq $reopen.browserPid -or
        $seed.regularWhilePrivateOpen.cookie -ne 'regular-fixture' -or $seed.regularWhilePrivateOpen.storage -ne 'regular-fixture' -or
        $seed.privateAfterWrite.cookie -ne 'private-fixture' -or $seed.privateAfterWrite.storage -ne 'private-fixture' -or
        $reopen.regularOnLaunch.cookie -ne 'regular-fixture' -or $reopen.regularOnLaunch.storage -ne 'regular-fixture' -or
        $null -ne $reopen.privateOnLaunch.cookie -or $null -ne $reopen.privateOnLaunch.storage) {
        throw 'Expected a fresh process/runtime, persisted regular state and empty private state on reopen.'
    }
    $files = @(Get-ChildItem -LiteralPath (Join-Path $profile 'webview2-downloads') -Force)
    if ($files.Count -ne 1 -or $files[0].PSIsContainer -or $files[0].Name -ne 'verified-fixture.bin' -or
        $files[0].FullName -ine $seed.download.path -or $files[0].Length -ne $fixture.size -or
        (Get-FileHash -LiteralPath $files[0].FullName).Hash -ine $fixture.sha256 -or
        (Get-FileHash -LiteralPath $fixtureSource).Hash -ine $fixture.sha256) {
        throw 'The single downloaded file did not retain the source bytes at the app-owned destination.'
    }
    $record.downloadIndependentlyVerified = $true
    $events = @()
    try {
        $events = @(Get-WinEvent -FilterHashtable @{ LogName='Application'; ProviderName='Application Error'; Id=1000; StartTime=$started } -ErrorAction Stop)
    } catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound,*') { throw } }
    $matched = @(foreach ($event in $events) {
        $data = @{}
        foreach ($field in ([xml]$event.ToXml()).Event.EventData.Data) { $data[$field.GetAttribute('Name')] = $field.InnerText }
        if ($data.AppPath -ieq $exe -and $data.ProcessId -match '^0x([\da-fA-F]+)$' -and
            [Convert]::ToInt32($Matches[1],16) -in @($seed.appPid,$reopen.appPid)) { $event.RecordId }
    })
    $record.matchingApplicationError1000 = $matched
    if ($matched.Count) { throw 'An Application Error event matched the exact package and app PID.' }
    $record.passed = $true
} catch {
    $record.failure = $_.Exception.Message
    throw
} finally {
    if ($server) {
        [IO.File]::WriteAllText((Join-Path $run 'stop-fixture'), '')
        if (!$server.WaitForExit(5000)) { $server.Kill(); [void]$server.WaitForExit(5000) }
        $server.Dispose()
    }
    $record.finishedAt = (Get-Date).ToString('o')
    $record | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $run 'webview2-proof.json') -Encoding UTF8
}

"WebView2 proof passed: $(Join-Path $run 'webview2-proof.json')"
