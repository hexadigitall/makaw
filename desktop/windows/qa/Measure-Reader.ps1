#Requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ArtifactDirectory,
    [Parameter(Mandatory)] [string]$RunDirectory,
    [ValidateRange(1, 20)] [int]$Samples = 5,
    [ValidateRange(1, 20)] [int]$EmptyProfileSamples = 1,
    [switch]$TraceFirstEmptyHome
)

$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'
$env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ([IO.Path]::GetPathRoot($stage) -ine 'D:\' -or [IO.Path]::GetPathRoot($run) -ine 'D:\' -or
    !(Test-Path -LiteralPath (Split-Path -Parent $run) -PathType Container) -or (Test-Path -LiteralPath $run)) {
    throw 'Use a fresh run directory on D: with an existing parent.'
}
$app = Join-Path $stage 'app'
$exe = Join-Path $app 'Makaw.Desktop.exe'
$marker = Join-Path $app 'qa-profile.txt'
$packageName = 'Hexadigitall.Makaw.DesktopReaderRecoveryQA'
$identity = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
$manifestPath = Join-Path $app 'AppxManifest.xml'
[xml]$manifest = Get-Content -LiteralPath $manifestPath -Raw
$package = Get-AppxPackage -Name $packageName
if (!$package -or $package.InstallLocation -ine $app -or !$package.IsDevelopmentMode -or
    $manifest.Package.Identity.GetAttribute('Name') -cne $packageName -or
    $manifest.SelectNodes("//*[local-name()='Extensions']").Count -ne 0) {
    throw 'Use only the already development-registered, association-free Reader Recovery QA identity.'
}

function Sha256([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Staged-Processes {
    Get-Process -Name 'Makaw.Desktop' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $exe }
}

if ((Sha256 $exe) -ne $identity.exeSha256 -or (Sha256 (Join-Path $app 'Makaw.Desktop.dll')) -ne $identity.applicationSha256 -or
    (Sha256 $identity.package) -ne $identity.msixSha256 -or
    (Sha256 $manifestPath) -ne $identity.sourceFileSha256.'packaging\AppxManifest.ReaderRecovery.xml') {
    throw 'The registered payload does not match its build evidence.'
}
foreach ($scope in 'Process', 'User', 'Machine') {
    if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) {
        throw 'Run without MAKAW_DESKTOP_QA_PROFILE overrides.'
    }
}
if (Staged-Processes) { throw 'Close only the Reader Recovery QA app before measuring it.' }
if ($TraceFirstEmptyHome) {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Optional startup ETW capture requires an elevated PowerShell session.'
    }
    $wpr = (Get-Command wpr.exe -CommandType Application | Select-Object -First 1).Source
    $traceProfile = Join-Path $PSScriptRoot 'ReaderStartup.wprp'
    $traceInstance = 'MakawReader-' + [guid]::NewGuid().ToString('N')
}
$priorMarker = [IO.File]::ReadAllBytes($marker)
$priorMarkerHash = Sha256 $marker
Add-Type -Path (Join-Path $PSScriptRoot 'NativeProbe.cs')
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$aumid = $package.PackageFamilyName + '!Makaw'
$pollMs = 50

function Original-ReaderState {
    $original = Get-AppxPackage -Name 'Hexadigitall.Makaw.DesktopQA'
    if (!$original) { return $null }
    $dir = $original.InstallLocation
    $profileMarker = Join-Path $dir 'qa-profile.txt'
    [ordered]@{
        package = $original.PackageFullName
        manifestSha256 = Sha256 (Join-Path $dir 'AppxManifest.xml')
        markerSha256 = if (Test-Path -LiteralPath $profileMarker) { Sha256 $profileMarker }
        pdfProgId = [Makaw.QA.NativeProbe]::PdfHandler($original.PackageFamilyName + '!Makaw')
        runningPids = @(Get-Process -Name 'Makaw.Desktop' -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -ieq (Join-Path $dir 'Makaw.Desktop.exe') } | Select-Object -ExpandProperty Id)
    }
}

function Wait-For([string]$Label, [scriptblock]$Check) {
    $timeout = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $found = & $Check; if ($found) { return $found } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds $pollMs
    } while ($timeout.Elapsed.TotalSeconds -lt 20)
    throw "Timed out waiting for $Label."
}

function Element($Root, [string]$Id) {
    $condition = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Id)
    $Root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
}

function Visible-Name($Root, [string]$Id, [string]$Name) {
    $control = Element $Root $Id
    $control -and !$control.Current.IsOffscreen -and $control.Current.Name -ceq $Name
}

function Ready-Control($Root, [string]$Id) {
    $control = Element $Root $Id
    $control -and $control.Current.IsEnabled -and !$control.Current.IsOffscreen
}

function Invoke-Control($Root, [string]$Id) {
    $control = Element $Root $Id
    $control.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}

function Open-Run([string]$LaunchArguments) {
    if (Staged-Processes) { throw 'Each run requires a new packaged process.' }
    $requestUtc = [datetime]::UtcNow
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $processId = [Makaw.QA.NativeProbe]::Launch($aumid, $LaunchArguments)
    $process = Get-Process -Id $processId
    $creationUtc = $process.StartTime.ToUniversalTime()
    if ($process.Path -ine $exe -or $creationUtc -lt $requestUtc.AddMilliseconds(-30)) {
        throw 'Activation did not return a new process from the measured package.'
    }
    $script:launchProcess = $process
    $result.activationPids += $processId
    $root = Wait-For 'the staged native window' {
        $process.Refresh()
        if ($process.HasExited) { throw "PID $processId exited during startup." }
        if ($process.MainWindowHandle -ne 0) {
            [System.Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
        }
    }
    [ordered]@{ process = $process; root = $root; timer = $timer; requestUtc = $requestUtc; creationUtc = $creationUtc }
}

function Measure-Home($Launch, [bool]$Restored) {
    $root = $Launch.root
    Wait-For 'Home with real state and an enabled action' {
        if (!(Ready-Control $root 'HomeOpenFile')) { return $false }
        if (!$Restored) { return (Visible-Name $root 'ReaderStatus' 'Ready to open a PDF') }
        (Visible-Name $root 'ReaderStatus' 'Reading activity restored') -and
            (Visible-Name $root 'ContinueTitle' 'Harbour report.pdf') -and
            (Visible-Name $root 'ContinueDocument' 'Continue on page 2') -and (Ready-Control $root 'ContinueDocument')
    } | Out-Null
    $Launch.timer.Stop()
    $elapsed = $Launch.timer.Elapsed.TotalMilliseconds
    $fromCreation = $elapsed - ($Launch.creationUtc - $Launch.requestUtc).TotalMilliseconds
    if ($fromCreation -lt 0) { throw 'The process creation timestamp does not match the measurement interval.' }
    [ordered]@{
        pid = $Launch.process.Id
        activationRequestUtc = $Launch.requestUtc.ToString('o')
        creationUtc = $Launch.creationUtc.ToString('o')
        readyObservedUtc = $Launch.requestUtc.AddMilliseconds($elapsed).ToString('o')
        activationRequestToReadyMs = [math]::Round($elapsed)
        processCreationToReadyMs = [math]::Round($fromCreation)
        dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($Launch.process.MainWindowHandle)
    }
}

function Measure-TracedEmptyHome {
    # Refuse to interfere with a default WPR recording; start and stop only this named instance.
    $status = & $wpr -status
    if ($LASTEXITCODE -ne 0 -or ($status -join "`n") -notmatch 'WPR is not recording') {
        throw 'Cannot verify that the default WPR session is idle; not starting a trace.'
    }
    $scratch = Join-Path $run 'wpr-scratch'
    [IO.Directory]::CreateDirectory($scratch) | Out-Null
    $etl = Join-Path $run 'reader-first-empty-home.etl'
    $trace = [ordered]@{
        trace = $etl; profileSha256 = Sha256 $traceProfile; instance = $traceInstance
        recordingMode = 'Memory (64 MiB buffers)'; status = 'Starting'
    }
    $result.startupTrace = $trace
    $startLog = & $wpr -start "${traceProfile}!MakawReaderStartup.Light" -recordtempto $scratch -instancename $traceInstance
    $startCode = $LASTEXITCODE
    $startLog | Set-Content -LiteralPath (Join-Path $run 'wpr-start.log') -Encoding utf8
    if ($startCode -ne 0) { throw "WPR failed to start (exit $startCode)." }
    $trace.status = 'Recording'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $trace.recordingReadyUtc = [datetime]::UtcNow.ToString('o')
    try {
        $launch = Open-Run ''
        $sample = Measure-Home $launch $false
        $trace.pid = $sample.pid
        $sample.traced = $true
        $sample
    } finally {
        $trace.stopRequestedUtc = [datetime]::UtcNow.ToString('o')
        $trace.captureToStopRequestMs = $clock.ElapsedMilliseconds
        try {
            $stopLog = & $wpr -stop $etl 'Makaw Reader Recovery QA: new process to enabled Home' -skipPdbGen -instancename $traceInstance
            $stopCode = $LASTEXITCODE
            $stopLog | Set-Content -LiteralPath (Join-Path $run 'wpr-stop.log') -Encoding utf8
            if ($stopCode -ne 0 -or !(Test-Path -LiteralPath $etl -PathType Leaf)) {
                throw "WPR did not save the trace (exit $stopCode)."
            }
            $trace.status = 'Saved'
            $trace.bytes = (Get-Item -LiteralPath $etl).Length
            $trace.sha256 = Sha256 $etl
        } finally {
            if ($trace.status -ne 'Saved') {
                & $wpr -cancel -instancename $traceInstance |
                    Set-Content -LiteralPath (Join-Path $run 'wpr-cancel.log') -Encoding utf8
                $trace.status = if ($LASTEXITCODE -eq 0) { 'Cancelled after save failure' } else { 'Cleanup not verified' }
            }
        }
    }
}

function Process-Tree($RootProcess) {
    $children = Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,CreationDate |
        Group-Object ParentProcessId -AsHashTable -AsString
    $queue = [Collections.Generic.Queue[Diagnostics.Process]]::new()
    $queue.Enqueue($RootProcess)
    while ($queue.Count) {
        $p = $queue.Dequeue()
        $p.Refresh()
        $start = $p.StartTime.ToUniversalTime()
        [ordered]@{
            pid = $p.Id; startUtc = $start.ToString('o'); name = $p.ProcessName
            workingSetBytes = $p.WorkingSet64; privateBytes = $p.PrivateMemorySize64; handles = $p.HandleCount
        }
        foreach ($child in $children[[string]$p.Id]) {
            if ($child.CreationDate.ToUniversalTime() -lt $start) { continue }
            $childProcess = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
            if ($childProcess -and $childProcess.StartTime.ToUniversalTime() -ge $start) { $queue.Enqueue($childProcess) }
        }
    }
}

function Close-Run($Process, $SeenTree = @()) {
    $null = $Process.Handle
    $clock = [Diagnostics.Stopwatch]::StartNew()
    if (![Makaw.QA.NativeProbe]::Close($Process.MainWindowHandle) -or !$Process.WaitForExit(15000)) {
        throw "PID $($Process.Id) did not exit on WM_CLOSE."
    }
    $close = [ordered]@{ pid = $Process.Id; exitCode = $Process.ExitCode; wmCloseToExitMs = $clock.ElapsedMilliseconds }
    $result.closes += $close
    if ($close.exitCode -ne 0) { throw ('PID {0} exited 0x{1:X8}.' -f $Process.Id, $close.exitCode) }
    $close.knownSurvivingPids = @($SeenTree | ForEach-Object {
        $remaining = Get-Process -Id $_.pid -ErrorAction SilentlyContinue
        if ($remaining -and $remaining.StartTime.ToUniversalTime().ToString('o') -eq $_.startUtc) { $_.pid }
    } | Sort-Object -Unique)
    if ($close.knownSurvivingPids.Count) { throw 'An observed process survived ordinary close.' }
    $close
}

function Summarize($Values) {
    $sorted = @($Values | Sort-Object)
    $n = $sorted.Count
    [ordered]@{
        median = ($sorted[[math]::Floor(($n - 1) / 2)] + $sorted[[math]::Floor($n / 2)]) / 2
        p95NearestRank = $sorted[[math]::Ceiling(0.95 * $n) - 1]
        min = $sorted[0]; max = $sorted[-1]
    }
}

$profile = Join-Path $run 'profile'
$pdf = Join-Path $run 'Harbour report.pdf'
[IO.Directory]::CreateDirectory($profile) | Out-Null
$fixture = Join-Path $PSScriptRoot 'make_reader_fixture.py'
& py.exe -3 -I -B $fixture $pdf
if ($LASTEXITCODE -ne 0) { throw 'Fixture generation failed.' }
$sourceHash = Sha256 $pdf
$original = Original-ReaderState
$started = Get-Date
$log = Join-Path $run 'reader-measurements.json'
$os = Get-CimInstance Win32_OperatingSystem
$disk = Get-Partition -DriveLetter D | Get-Disk
$result = [ordered]@{
    scope = 'Development registration; new processes, OS caches not reset, no physical input; not a release budget check'
    firstEmptyHomeEtwRequested = [bool]$TraceFirstEmptyHome
    package = $package.PackageFullName; installLocation = $app; sourceCommit = $identity.sourceCommit
    exeSha256 = $identity.exeSha256; msixSha256 = $identity.msixSha256; applicationSha256 = $identity.applicationSha256
    harnessSha256 = Sha256 $PSCommandPath; probeSha256 = Sha256 (Join-Path $PSScriptRoot 'NativeProbe.cs')
    fixtureSha256 = $sourceHash; profile = $profile; startedAt = $started.ToString('o'); pollMs = $pollMs
    hardware = [ordered]@{
        os = "$($os.Caption) ($($os.BuildNumber))"; osMemoryKiB = $os.TotalVisibleMemorySize
        cpu = (Get-CimInstance Win32_Processor).Name
        gpu = @(Get-CimInstance Win32_VideoController | Select-Object Name, DriverVersion, CurrentRefreshRate)
        stageDisk = $disk | Select-Object FriendlyName, BusType, Size
        stageMediaType = (Get-PhysicalDisk | Where-Object FriendlyName -eq $disk.FriendlyName).MediaType
        powerScheme = (powercfg /GETACTIVESCHEME).Trim()
    }
    memoryMethod = 'Snapshot >=30 seconds after Home readiness; root plus observed descendants by parent PID and start time. Working-set sums may double-count shared pages; private bytes reported separately. No ETW or shared-system-process attribution.'
    expectedRestoredSamples = $Samples; expectedEmptyProfileSamples = $EmptyProfileSamples
    activationPids = @(); closes = @(); emptyHomeSamples = @(); restoredSamples = @(); passed = $false
    originalReaderBefore = $original
}

try {
    for ($i = 1; $i -le $EmptyProfileSamples; $i++) {
        $emptyProfile = if ($i -eq 1) { $profile } else { Join-Path $run "profile-empty-$i" }
        [IO.Directory]::CreateDirectory($emptyProfile) | Out-Null
        if (@(Get-ChildItem -LiteralPath $emptyProfile -Force).Count) { throw 'Empty Home timing requires an unused profile.' }
        [IO.File]::WriteAllText($marker, $emptyProfile)
        if ($TraceFirstEmptyHome -and $i -eq 1) {
            $sample = Measure-TracedEmptyHome
            $launch = @{ process = $script:launchProcess }
        } else {
            $launch = Open-Run ''
            $sample = Measure-Home $launch $false
            $sample.traced = $false
        }
        $sample.number = $i
        $sample.profile = $emptyProfile
        $result.emptyHomeSamples += $sample
        if ($i -eq 1) { $result.emptyHome = $sample }
        $sample.close = Close-Run $launch.process @(Process-Tree $launch.process)
        "Empty-profile Home / ordinary close: sample $i of $EmptyProfileSamples."
    }

    [IO.File]::WriteAllText($marker, $profile)
    $launch = Open-Run ('"{0}"' -f $pdf)
    Wait-For 'fixture page 1 and enabled Next Page' {
        (Visible-Name $launch.root 'RenderedPdfPage' 'Page 1 of 2') -and (Ready-Control $launch.root 'NextPage')
    } | Out-Null
    Invoke-Control $launch.root 'NextPage'
    Wait-For 'fixture page 2 and enabled bookmark' {
        (Visible-Name $launch.root 'RenderedPdfPage' 'Page 2 of 2') -and (Ready-Control $launch.root 'BookmarkPage')
    } | Out-Null
    Invoke-Control $launch.root 'BookmarkPage'
    Wait-For 'fixture page 2 bookmark' { Visible-Name $launch.root 'ReaderStatus' 'Bookmarked page 2' } | Out-Null
    $null = Close-Run $launch.process

    for ($i = 1; $i -le $Samples; $i++) {
        $launch = Open-Run ''
        $sample = Measure-Home $launch $true
        $sample.number = $i
        $result.restoredSamples += $sample
        $idle = [Diagnostics.Stopwatch]::StartNew()
        Start-Sleep -Seconds 30
        $sample.homeTree = @(Process-Tree $launch.process)
        $sample.homeIdleSeconds = [math]::Round($idle.Elapsed.TotalSeconds, 2)
        $sample.homeWorkingSetBytes = ($sample.homeTree.workingSetBytes | Measure-Object -Sum).Sum
        $sample.homePrivateBytes = ($sample.homeTree.privateBytes | Measure-Object -Sum).Sum
        $continue = [Diagnostics.Stopwatch]::StartNew()
        Invoke-Control $launch.root 'ContinueDocument'
        Wait-For 'decoded page 2 and enabled Reader controls' {
            (Visible-Name $launch.root 'RenderedPdfPage' 'Page 2 of 2') -and
            (Visible-Name $launch.root 'ReaderStatus' 'PDF opened') -and (Ready-Control $launch.root 'FindQuery')
        } | Out-Null
        $sample.continueToPageMs = $continue.ElapsedMilliseconds
        if (!(Visible-Name $launch.root 'BookmarkPage' 'Remove Bookmark')) { throw 'Page bookmark did not restore.' }
        $sample.pageAndBookmarkRestored = 2
        $sample.close = Close-Run $launch.process ($sample.homeTree + @(Process-Tree $launch.process))
        "Restored Home / Continue / ordinary close: sample $i of $Samples."
    }

    $verifyDb = @'
import json, sqlite3, sys
from contextlib import closing
from pathlib import Path

profile, pdf, sha = sys.argv[1:]
with closing(sqlite3.connect((Path(profile) / "makaw.db").as_uri() + "?mode=ro", uri=True)) as db:
    integrity = db.execute("PRAGMA integrity_check").fetchall()
    saved = db.execute(
        "SELECT d.path, lower(d.content_hash), d.page, d.page_count, b.page "
        "FROM reader_documents d JOIN reader_bookmarks b ON b.document_id = d.id"
    ).fetchall()
if integrity != [("ok",)] or saved != [(pdf, sha, 2, 2, 2)]:
    raise SystemExit("SQLite integrity or exact page/bookmark check failed")
print(json.dumps({"integrity": "ok", "page": 2, "bookmark": 2, "contentSha256": sha}))
'@
    $result.diskState = & py.exe -3 -I -B -c $verifyDb $profile $pdf $sourceHash | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $result.diskState.integrity -ne 'ok' -or (Sha256 $pdf) -cne $sourceHash) {
        throw 'The fixture or durable page/bookmark integrity check failed.'
    }
    $untraced = @($result.emptyHomeSamples | Where-Object { !$_.traced })
    $result.summary = [ordered]@{
        processCreationToEmptyHomeMs = if ($untraced.Count) {
            Summarize $untraced.processCreationToReadyMs
        }
        processCreationToRestoredHomeMs = Summarize $result.restoredSamples.processCreationToReadyMs
        continueToPageMs = Summarize $result.restoredSamples.continueToPageMs
        peakSettledHomeWorkingSetBytes = ($result.restoredSamples.homeWorkingSetBytes | Measure-Object -Maximum).Maximum
        peakSettledHomePrivateBytes = ($result.restoredSamples.homePrivateBytes | Measure-Object -Maximum).Maximum
    }
    Start-Sleep -Seconds 1
    $events = try {
        Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $started }
    } catch {
        if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw }
    }
    $result.matchingCrashEventRecordIds = @(foreach ($event in $events) {
        $data = ([xml]$event.ToXml()).Event.EventData.Data
        $eventPath = ($data | Where-Object Name -eq 'AppPath').'#text'
        if ($eventPath -ine $exe) { continue }
        $eventProcessId = ($data | Where-Object Name -eq 'ProcessId').'#text'
        if ($result.activationPids -contains [Convert]::ToInt32(($eventProcessId -replace '^0x', ''), 16)) { $event.RecordId }
    })
    if ($result.matchingCrashEventRecordIds.Count) { throw 'Detected a staged-process Application Error event.' }
    $result.passed = $true
} catch {
    $result.failure = $_.Exception.Message
    throw
} finally {
    try {
        if ($launchProcess -and !$launchProcess.HasExited -and $launchProcess.MainWindowHandle -ne 0) {
            $null = Close-Run $launchProcess
        }
    } finally {
        try {
            [IO.File]::WriteAllBytes($marker, $priorMarker)
            $result.recoveryMarkerRestored = (Sha256 $marker) -ceq $priorMarkerHash
            $result.originalReaderAfter = Original-ReaderState
            $result.originalReaderUnchanged = ($result.originalReaderAfter | ConvertTo-Json -Compress) -ceq ($original | ConvertTo-Json -Compress)
            if (!$result.recoveryMarkerRestored -or !$result.originalReaderUnchanged) { throw 'The package/profile isolation check did not match.' }
        } catch {
            $result.passed = $false
            $result.isolationFailure = $_.Exception.Message
            throw
        } finally {
            $result.finishedAt = (Get-Date).ToString('o')
            $result | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $log -Encoding utf8
        }
    }
}

"Reader measurement baseline recorded: $log"
