[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ArtifactDirectory,
    [Parameter(Mandatory)] [string]$RunDirectory,
    [switch]$DesktopInput,
    [switch]$PermissionRecovery
)

$ErrorActionPreference = 'Stop'
if ($PermissionRecovery -and $DesktopInput) { throw 'Permission recovery is a UI Automation run without injected desktop input.' }
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ([IO.Path]::GetPathRoot($run) -ine 'D:\' -or [IO.Path]::GetPathRoot($stage) -ine 'D:\' -or
    !(Test-Path -LiteralPath (Split-Path -Parent $run) -PathType Container) -or (Test-Path -LiteralPath $run)) {
    throw 'Use a fresh run directory on D: with an existing parent.'
}
$app = Join-Path $stage 'app'
$exe = Join-Path $app 'Makaw.Desktop.exe'
$identity = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
$env:TEMP = 'D:\Makaw-QA\tmp'
$env:TMP = $env:TEMP
Add-Type -Path (Join-Path $PSScriptRoot 'NativeProbe.cs')
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes

function Sha256([string]$File) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($File)
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
    finally { $stream.Dispose(); $sha.Dispose() }
}

if ((Sha256 $exe) -ne $identity.exeSha256 -or (Sha256 (Join-Path $app 'Makaw.Desktop.dll')) -ne $identity.applicationSha256 -or
    (Sha256 $identity.package) -ne $identity.msixSha256) {
    throw 'The staged application does not match the recorded artifact.'
}

foreach ($resource in @('App.xbf','MainWindow.xbf','Makaw.Desktop.pri')) {
    if (!(Test-Path -LiteralPath (Join-Path $app $resource) -PathType Leaf)) { throw "Missing compiled WinUI resource $resource" }
}
if (Get-Process -Name 'Makaw.Desktop' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $exe }) {
    throw 'Close the staged QA app before starting a new disposable run.'
}

$packageName = if ($PermissionRecovery) { 'Hexadigitall.Makaw.DesktopReaderRecoveryQA' } else { 'Hexadigitall.Makaw.DesktopQA' }
$manifestPath = Join-Path $app 'AppxManifest.xml'
[xml]$manifest = Get-Content -LiteralPath $manifestPath -Raw
if ($manifest.Package.Identity.GetAttribute('Name') -ne $packageName -or
    ($PermissionRecovery -and $manifest.SelectNodes("//*[local-name()='Extensions']").Count -ne 0)) {
    throw 'Unexpected QA identity or activation extensions in the staged manifest.'
}
foreach ($scope in 'Process', 'User', 'Machine') {
    if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) {
        throw 'A QA profile environment override is set. Use a session without the override.'
    }
}
$package = Get-AppxPackage -Name $packageName
if (!$package) {
    Add-AppxPackage -Register $manifestPath
    $package = Get-AppxPackage -Name $packageName
}
if (!$package -or $package.InstallLocation -ine $app -or !$package.IsDevelopmentMode) {
    throw 'Expected the QA identity registered from the exact staged development package.'
}
$aumid = $package.PackageFamilyName + '!Makaw'
$handler = if (!$PermissionRecovery) { [Makaw.QA.NativeProbe]::PdfHandler($aumid) }

$profile = Join-Path $run 'profile'
[IO.Directory]::CreateDirectory($profile) | Out-Null
[IO.File]::WriteAllText((Join-Path $app 'qa-profile.txt'), $profile)
$pdf = Join-Path $run 'Harbour report.pdf'
$other = Join-Path $run 'Project notes.pdf'
$blocked = Join-Path $run 'Password export.pdf'
$fixture = Join-Path $PSScriptRoot 'make_reader_fixture.py'
& py.exe -3 -I -B $fixture $pdf
if ($LASTEXITCODE -ne 0) { throw 'Could not generate the primary fixture' }
& py.exe -3 -I -B $fixture $other --title 'Project notes' --phrase 'A different document'
if ($LASTEXITCODE -ne 0) { throw 'Could not generate the alternate fixture' }
Copy-Item -LiteralPath $pdf -Destination $blocked
$original = Sha256 $pdf
$originalOther = Sha256 $other

$started = Get-Date
$record = [ordered]@{
    packageName = $package.PackageFullName; registeredFrom = $app; deployment = 'loose MSIX development registration'
    msixSha256 = $identity.msixSha256; exeSha256 = $identity.exeSha256; applicationSha256 = $identity.applicationSha256
    runnerSha256 = Sha256 $PSCommandPath
    profile = $profile; sourceSha256 = $original; startedAt = $started.ToString('o')
    activation = if ($PermissionRecovery) { 'packaged launch with a fixture path (no PDF association)' } else { 'registered PDF Open With handler' }
    checks = [ordered]@{}; cycles = @(); processIds = @(); passed = $false
}
$log = Join-Path $run 'reader-proof.json'

function Wait-For([string]$Label, [scriptblock]$Check, [int]$Seconds = 20) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $value = & $Check; if ($value) { return $value } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 120
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out waiting for $Label"
}

function Reader-Process {
    Get-Process -Name 'Makaw.Desktop' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $exe -and $_.MainWindowHandle -ne 0 }
}

function Element([IntPtr]$Window, [string]$Id) {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($Window)
    $match = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Id)
    $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $match)
}

function Wait-Name([IntPtr]$Window, [string]$Id, [string]$Name) {
    Wait-For "$Id to read '$Name'" { (Element $Window $Id).Current.Name -eq $Name } | Out-Null
}

function Invoke-Control([IntPtr]$Window, [string]$Id) {
    $control = Wait-For $Id { $element = Element $Window $Id; if ($element -and $element.Current.IsEnabled) { $element } }
    $pattern = $null
    if ($control.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke() }
    elseif ($control.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { $pattern.Toggle() }
    else { throw "No native Invoke or Toggle pattern for $Id" }
}

function Open-Fixture([string]$Path) {
    if ($PermissionRecovery) { $null = [Makaw.QA.NativeProbe]::Launch($aumid, ('"{0}"' -f $Path)) }
    else { [Makaw.QA.NativeProbe]::OpenWith($handler, $Path) }
}

function Close-Reader($Process) {
    $Process.Refresh()
    $bounds = [Makaw.QA.NativeProbe]::Bounds($Process.MainWindowHandle)
    # Open the process handle before close to retain its actual exit code.
    $null = $Process.Handle
    if (![Makaw.QA.NativeProbe]::Close($Process.MainWindowHandle) -or !$Process.WaitForExit(15000)) {
        throw "PID $($Process.Id) did not close normally"
    }
    $record.cycles += [ordered]@{ pid = $Process.Id; bounds = $bounds; exitCode = $Process.ExitCode }
    if ($Process.ExitCode -ne 0) { throw ('PID {0} exited 0x{1:X8}' -f $Process.Id, $Process.ExitCode) }
}

function Save-ReaderImage([IntPtr]$Window, [string]$Path) {
    if (!$DesktopInput -or [Makaw.QA.NativeProbe]::GetForegroundWindow() -ne $Window) { return }
    Add-Type -AssemblyName System.Drawing
    $r = [Makaw.QA.NativeProbe]::Bounds($Window)
    # Crop the invisible resize border; capture only this synthetic fixture window.
    $bitmap = [System.Drawing.Bitmap]::new($r[2] - 16, $r[3] - 12)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($r[0] + 8, $r[1] + 2, 0, 0, $bitmap.Size)
        $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
        $record.checks.screenshot = $Path
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}

try {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Open-Fixture $pdf
    $process = Wait-For 'cold Reader window' { Reader-Process }
    $record.processIds += $process.Id
    $hwnd = $process.MainWindowHandle
    Wait-Name $hwnd 'ReaderTitle' 'Harbour report.pdf'
    Wait-Name $hwnd 'PageStatus' 'Page 1 of 2'
    if ($PermissionRecovery) { $record.checks.coldLaunchToReaderMs = $clock.ElapsedMilliseconds }
    else {
        $record.checks.coldShellFileToReaderMs = $clock.ElapsedMilliseconds
        $record.checks.nativeRegisteredPdfHandler = $handler
    }
    $record.checks.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($hwnd)

    $record.checks.keyboardFindFocus = 'NOT RUN'
    if ($DesktopInput -and [Makaw.QA.NativeProbe]::TryKeyChord($hwnd, 0x11, 0x46)) {
        Wait-For 'Ctrl+F to focus PDF search' { [System.Windows.Automation.AutomationElement]::FocusedElement.Current.AutomationId -eq 'FindQuery' } | Out-Null
        $record.checks.keyboardFindFocus = 'PASS'
    }
    $find = Element $hwnd 'FindQuery'
    $find.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('Harbour marker ultraviolet')
    Invoke-Control $hwnd 'FindNext'
    Wait-Name $hwnd 'ReaderStatus' 'Found on page 2'
    Wait-Name $hwnd 'RenderedPdfPage' 'Page 2 of 2'
    Invoke-Control $hwnd 'BookmarkPage'
    Wait-Name $hwnd 'ReaderStatus' 'Bookmarked page 2'
    $record.checks.textSearchAndBookmark = 2
    Invoke-Control $hwnd 'ReaderDetails'
    Invoke-Control $hwnd 'ReadPageText'
    Wait-For 'searchable page text exposed through Windows UI Automation' {
        $text = Element $hwnd 'PageText'
        $text -and $text.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value -like '*Harbour marker ultraviolet*'
    } | Out-Null
    $record.checks.pageTextExposedToUIAutomation = $true
    Save-ReaderImage $hwnd (Join-Path $run 'reader-page-2.png')
    Invoke-Control $hwnd 'ReaderDetails'

    $record.checks.osSnapShortcut = 'NOT RUN'
    if ($DesktopInput -and [Makaw.QA.NativeProbe]::TryKeyChord($hwnd, 0x5B, 0x25)) {
        $workArea = [Makaw.QA.NativeProbe]::WorkArea($hwnd)
        $snap = $null
        try {
            $snap = Wait-For 'OS Snap left half' {
                $rect = [Makaw.QA.NativeProbe]::Bounds($hwnd)
                if ([Math]::Abs($rect[0] - $workArea[0]) -le 24 -and
                    [Math]::Abs($rect[2] - $workArea[2] / 2) -le 24 -and
                    [Math]::Abs($rect[3] - $workArea[3]) -le 24) { ,$rect }
            } 4
        } catch {
            $record.checks.osSnapShortcut = 'NOT OBSERVED'
        }
        if ($snap) {
            Wait-Name $hwnd 'PageStatus' 'Page 2 of 2'
            $record.checks.osSnapShortcut = [ordered]@{ input = 'automated Win+Left'; workArea = $workArea; snappedBounds = $snap }
        }
    }

    if (![Makaw.QA.NativeProbe]::Resize($hwnd, 700)) { throw 'Native narrow resize failed' }
    Wait-Name $hwnd 'PageStatus' 'Page 2 of 2'
    Invoke-Control $hwnd 'HomeNavigation'
    Wait-Name $hwnd 'ContinueDocument' 'Continue on page 2'
    Invoke-Control $hwnd 'DocumentsNavigation'
    Wait-Name $hwnd 'PageStatus' 'Page 2 of 2'
    $record.checks.compactResizeAndWorkspaceReturn = [Makaw.QA.NativeProbe]::Bounds($hwnd)

    Open-Fixture $other
    Wait-Name $hwnd 'ReaderTitle' 'Project notes.pdf'
    Wait-Name $hwnd 'PageStatus' 'Page 1 of 2'
    Open-Fixture $blocked
    Wait-For 'privacy exclusion' { (Element $hwnd 'ReaderStatus').Current.Name -like '*excluded by Makaw*' } | Out-Null
    Wait-Name $hwnd 'ReaderTitle' 'Project notes.pdf'
    Open-Fixture $pdf
    Wait-Name $hwnd 'ReaderTitle' 'Harbour report.pdf'
    Wait-Name $hwnd 'PageStatus' 'Page 2 of 2'
    if ($PermissionRecovery) { $record.checks.warmLaunchSameWindow = $process.Id }
    else { $record.checks.warmOpenWithSameWindow = $process.Id }
    $record.checks.excludedPdfDidNotReplaceReader = $true
    Close-Reader $process

    $nextPid = [Makaw.QA.NativeProbe]::Launch($aumid)
    $process = Wait-For 'reopened Home' { Reader-Process }
    if ($process.Id -ne $nextPid) { throw 'Home did not reopen in a new registered process' }
    $record.processIds += $process.Id
    $hwnd = $process.MainWindowHandle
    Wait-Name $hwnd 'ContinueTitle' 'Harbour report.pdf'
    Wait-Name $hwnd 'ContinueDocument' 'Continue on page 2'
    $record.checks.restoredWindowBounds = [Makaw.QA.NativeProbe]::Bounds($hwnd)
    if ($record.checks.restoredWindowBounds[2] -ne $record.cycles[0].bounds[2]) { throw 'Window width was not restored' }

    if ($PermissionRecovery) {
        # Revoke only data-read access to this run's generated file. Never change a profile or folder ACL.
        $acl = Get-Acl -LiteralPath $pdf
        $deniedAcl = Get-Acl -LiteralPath $pdf
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $rule = [Security.AccessControl.FileSystemAccessRule]::new($sid, 'ReadData', 'Deny')
        $deniedAcl.AddAccessRule($rule)
        $access = [Security.AccessControl.AccessControlSections]::Access
        $originalDacl = $acl.GetSecurityDescriptorSddlForm($access)
        $record.checks.permissionRecovery = [ordered]@{}
        try {
            Set-Acl -LiteralPath $pdf -AclObject $deniedAcl
            $read = $null
            try {
                $read = [IO.File]::OpenRead($pdf)
                throw 'The fixture still allows data reads; no permission fault was injected.'
            } catch [UnauthorizedAccessException] {
                $record.checks.permissionRecovery.osDeniedRead = $true
            } finally {
                if ($read) { $read.Dispose() }
            }
            Invoke-Control $hwnd 'ContinueDocument'
            $message = "Makaw can’t access this file or profile. Check its permissions and try again."
            Wait-Name $hwnd 'ReaderStatus' $message
            Wait-Name $hwnd 'ContinueTitle' 'Harbour report.pdf'
            Wait-Name $hwnd 'ContinueDocument' 'Continue on page 2'
            if (Element $hwnd 'RenderedPdfPage') { throw 'The blocked source was rendered despite denied read access.' }
            $record.checks.permissionRecovery.status = (Element $hwnd 'ReaderStatus').Current.Name
        } finally {
            $restore = Get-Acl -LiteralPath $pdf
            $restore.SetSecurityDescriptorSddlForm($originalDacl, $access)
            Set-Acl -LiteralPath $pdf -AclObject $restore
            $restoredDacl = (Get-Acl -LiteralPath $pdf).GetSecurityDescriptorSddlForm($access)
            # Windows can set the auto-inherited control bit when writing a DACL. Compare the rules and protection flag.
            $record.checks.permissionRecovery.daclRulesRestored = ($restoredDacl -creplace '^D:((?:P|AR)*)AI', 'D:$1') -ceq
                ($originalDacl -creplace '^D:((?:P|AR)*)AI', 'D:$1')
            if (!$record.checks.permissionRecovery.daclRulesRestored) { throw 'The fixture access rules did not restore.' }
        }
        Invoke-Control $hwnd 'ContinueDocument'
        Wait-Name $hwnd 'RenderedPdfPage' 'Page 2 of 2'
        Wait-Name $hwnd 'BookmarkPage' 'Remove Bookmark'
        $record.checks.permissionRecovery.sameWindow = $process.Id
        $record.checks.permissionRecovery.restoredPage = 2
        $record.checks.permissionRecovery.bookmarkRestored = $true
    } else {
        $moved = $pdf + '.away'
        Move-Item -LiteralPath $pdf -Destination $moved
        try {
            Invoke-Control $hwnd 'ContinueDocument'
            Wait-For 'missing-source recovery' { (Element $hwnd 'ReaderStatus').Current.Name -like '*could not be found*' } | Out-Null
        } finally {
            Move-Item -LiteralPath $moved -Destination $pdf
        }
        Invoke-Control $hwnd 'ContinueDocument'
        Wait-Name $hwnd 'RenderedPdfPage' 'Page 2 of 2'
        Wait-Name $hwnd 'BookmarkPage' 'Remove Bookmark'
        $record.checks.missingSourceRetryAndBookmarkRestore = 2
    }
    $record.checks.sourceHashesMatch = (Sha256 $pdf) -eq $original -and (Sha256 $other) -eq $originalOther
    if (!$record.checks.sourceHashesMatch) { throw 'A source fixture changed' }
    Close-Reader $process
    if (!(Test-Path -LiteralPath (Join-Path $profile 'makaw.db') -PathType Leaf)) { throw 'Disposable reading DB missing' }
    $record.passed = $true
} catch {
    $record.failure = $_.Exception.Message
    throw
} finally {
    $record.finishedAt = (Get-Date).ToString('o')
    $record | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath $log -Encoding UTF8
}

"Reader proof passed: $log"
