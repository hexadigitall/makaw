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
$build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
foreach ($pair in @(@($exe, $build.exeSha256), @((Join-Path $app 'Makaw.Desktop.dll'), $build.applicationSha256),
        @($build.package, $build.msixSha256))) {
    if ((Get-FileHash -LiteralPath $pair[0]).Hash -ine $pair[1]) { throw "Artifact digest mismatch: $($pair[0])" }
}

$packageName = 'Hexadigitall.Makaw.DesktopConPtyQA'
$package = Get-AppxPackage -Name $packageName
if (!$package) {
    Add-AppxPackage -Register (Join-Path $app 'AppxManifest.xml')
    $package = Get-AppxPackage -Name $packageName
}
if (!$package -or $package.InstallLocation -ine $app -or !$package.IsDevelopmentMode) {
    throw 'Expected the QA identity from this exact stage. Do not replace a different installation by accident.'
}
if (Get-Process -Name 'Makaw.Desktop' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $exe }) {
    throw 'Close the staged QA app before starting a fresh disposable profile.'
}

Add-Type -Path (Join-Path $PSScriptRoot 'NativeProbe.cs')
$profile = Join-Path $run 'profile'
[IO.Directory]::CreateDirectory($profile) | Out-Null
[IO.File]::WriteAllText((Join-Path $app 'qa-profile.txt'), $profile)
[IO.File]::WriteAllText((Join-Path $profile 'enable-conpty-proof'), '')
$started = Get-Date
$record = [ordered]@{
    packageName = $package.PackageFullName; registeredFrom = $app; deployment = 'loose MSIX development registration'
    sourceCommit = $build.sourceCommit; msixSha256 = $build.msixSha256; exeSha256 = $build.exeSha256
    applicationSha256 = $build.applicationSha256; harnessSha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash.ToLowerInvariant()
    osVersion = [Environment]::OSVersion.Version.ToString(); startedAt = $started.ToString('o'); profile = $profile
    passed = $false
}
$readyPath = Join-Path $profile 'terminal-close.json'
$resultPath = Join-Path $profile 'terminal-proof.json'

try {
    $appPid = [Makaw.QA.NativeProbe]::Launch($package.PackageFamilyName + '!Makaw', '--qa-conpty')
    $record.appPid = $appPid
    $process = Get-Process -Id $appPid
    $null = $process.Handle
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $process.Refresh()
        if ($process.HasExited) { throw "QA process exited early with code $($process.ExitCode)" }
        if (Test-Path -LiteralPath $resultPath) {
            $failure = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
            throw "ConPTY did not reach the close checkpoint: $($failure.error)"
        }
        $window = $process.MainWindowHandle
        if ($window -ne 0 -and (Test-Path -LiteralPath $readyPath)) { break }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt 45)
    if ($process.Path -ine $exe -or $window -eq 0 -or !(Test-Path -LiteralPath $readyPath)) {
        throw 'The exact activated package did not reach the active-shell checkpoint.'
    }
    $checkpoint = Get-Content -LiteralPath $readyPath -Raw | ConvertFrom-Json
    if ($checkpoint.appPid -ne $appPid) { throw 'Checkpoint did not come from the activated package process.' }
    $children = @((Get-Process -Id $checkpoint.activeShellPid), (Get-Process -Id $checkpoint.detachedChildPid))
    foreach ($child in $children) {
        $null = $child.Handle
        if ($child.HasExited -or $child.Path -ine $checkpoint.shell) { throw 'The fixture PowerShell process tree was not running.' }
    }
    $record.liveShellPidsBeforeClose = @($children | ForEach-Object Id)
    $clock.Restart()
    if (![Makaw.QA.NativeProbe]::Close($window) -or !$process.WaitForExit(15000)) {
        throw 'The exact QA window did not exit after a normal WM_CLOSE.'
    }
    $record.closeToAppExitMs = $clock.ElapsedMilliseconds
    $record.appExitCode = $process.ExitCode
    if ($process.ExitCode -ne 0) { throw "Application exited with code $($process.ExitCode)" }
    $record.shellExits = @($children | ForEach-Object {
        if (!$_.WaitForExit(1000)) { throw "Fixture process $($_.Id) outlived app close." }
        [pscustomobject]@{ pid = $_.Id; exitCode = $_.ExitCode }
    })
    $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
    $record.applicationTrace = $result
    if (!$result.passed -or !$result.activeTreeExited -or $result.appPid -ne $appPid -or
        !$result.missingWorkingDirectoryRejected -or $result.missingShellWin32Error -ne 2 -or
        $result.initialSize -ne '80x24' -or $result.resizedTo -ne '113x37' -or
        $result.inputReadBack -ne 'da1-typed' -or $result.normalExitCode -ne 17) {
        throw "Incomplete application-side evidence: $($result.error)"
    }
    $record.passed = $true
} catch {
    $record.failure = $_.Exception.Message
    throw
} finally {
    if ($process -and !$process.HasExited -and $process.Path -ieq $exe -and $process.MainWindowHandle -ne 0) {
        [void][Makaw.QA.NativeProbe]::Close($process.MainWindowHandle)
        [void]$process.WaitForExit(15000)
    }
    if ($process) { $process.Dispose() }
    foreach ($child in $children) { $child.Dispose() }
    $record.finishedAt = (Get-Date).ToString('o')
    $record | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $run 'conpty-proof.json') -Encoding UTF8
}

"ConPTY proof passed: $(Join-Path $run 'conpty-proof.json')"
