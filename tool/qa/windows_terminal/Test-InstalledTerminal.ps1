#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ArtifactDirectory, [Parameter(Mandatory)][string]$RunDirectory, [switch]$ControlsOnly, [string]$ResumeStartupReceipt)
$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'; $env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ($stage -notlike 'D:\Makaw-QA\*' -or $run -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $run) -or
    $run.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Use a D: QA stage and a fresh, separate run.' }
[IO.Directory]::CreateDirectory($run) | Out-Null
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$failedStartup = $null; $fixtureRun = $run
if ($ResumeStartupReceipt) {
    $priorReceipt = (Resolve-Path -LiteralPath $ResumeStartupReceipt).Path
    $fixtureRun = Split-Path -Parent $priorReceipt
    if ($fixtureRun -notlike 'D:\Makaw-QA\WD3C-terminal-proof-*' -or (Split-Path -Leaf $priorReceipt) -cne 'terminal-ui.json' -or
        $fixtureRun -ieq $run -or (Split-Path -Parent $fixtureRun) -ine 'D:\Makaw-QA') { throw 'Only a retained, distinct Terminal proof fixture may be resumed.' }
    $failedStartup = Get-Content -LiteralPath $priorReceipt -Raw | ConvertFrom-Json
    if ($failedStartup.passed -or $failedStartup.checks.Count -ne 0 -or !$failedStartup.appPid -or
        $failedStartup.phase -cne 'exact installed startup without a shell' -or
        $failedStartup.failure -cne 'Timed out waiting for exact new Studio Terminal QA app window.') {
        throw 'Resume requires an activation that timed out before acting on a window.'
    }
}
$fixture = Join-Path $fixtureRun 'Project Élan — shell'
$alternate = Join-Path $fixtureRun 'Another project'
$child = Join-Path $fixture 'src files'
$profile = Join-Path $fixtureRun 'profile'
$app = Join-Path $stage 'app'; $exe = Join-Path $app 'Makaw.Desktop.exe'; $marker = Join-Path $app 'qa-profile.txt'
$identity = 'Hexadigitall.Makaw.DesktopStudioTerminalQA'
$proc = $null; $hwnd = [IntPtr]::Zero; $root = $null; $changedMarker = $false
$result = [ordered]@{
    expectedChecks = 9; startedAt = (Get-Date).ToString('o')
    scope = 'Installed association-free WinUI payload and owned native picker. Not physical or release qualification.'
    inputMode = if ($ControlsOnly) { 'exact-window UI Automation; no injected keys' } else { 'exact-window UI Automation and foreground-guarded injected keys' }
    keyboardChecksIncluded = !$ControlsOnly
    phase = 'preflight'; checks = @(); passed = $false
}
$result.harnessSha256 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()

function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Preview-Processes { Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object { !$_.HasExited -and $_.Path -ieq $exe } }
function Get-Preservation {
    $pdf = Get-Item -LiteralPath 'Registry::HKEY_CLASSES_ROOT\.pdf\OpenWithProgids' -ErrorAction SilentlyContinue
    [ordered]@{
        otherPackages = @(Get-AppxPackage -Name 'Hexadigitall.Makaw.*' | Where-Object Name -CNE $identity | Sort-Object Name | ForEach-Object {
            $otherMarker = Join-Path $_.InstallLocation 'qa-profile.txt'
            [ordered]@{ name = $_.PackageFullName; location = $_.InstallLocation; manifest = Sha (Join-Path $_.InstallLocation 'AppxManifest.xml'); marker = if (Test-Path -LiteralPath $otherMarker) { Sha $otherMarker } }
        }); defaultPdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
        openWith = @(if ($pdf) { $pdf.GetValueNames() | Sort-Object })
    } | ConvertTo-Json -Depth 7 -Compress
}
function Await-State([string]$Description, [scriptblock]$Predicate, [int]$Seconds = 15) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $found = & $Predicate; if ($found) { return $found } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out waiting for $Description."
}
function Find-Elements($Within, $Property, [string]$Value) {
    $condition = [System.Windows.Automation.PropertyCondition]::new($Property, $Value)
    $Within.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition) | Where-Object { $_.Current.ProcessId -eq $proc.Id -and !$_.Current.IsOffscreen }
}
function Control([string]$Id, [string]$Label = '') {
    Find-Elements $root ([System.Windows.Automation.AutomationElement]::AutomationIdProperty) $Id |
        Where-Object { !$Label -or $_.Current.Name -ceq $Label } | Select-Object -First 1
}
function Enabled([string]$Id) { $e = Control $Id; $e -and $e.Current.IsEnabled }
function Invoke-Element($Element) {
    if (!$Element -or !$Element.Current.IsEnabled -or $Element.Current.ProcessId -ne $proc.Id -or
        [Makaw.QA.FolderPickerProbe]::Pid($hwnd) -ne $proc.Id) { throw 'Target is not an enabled Studio Terminal QA control.' }
    $pattern = $null
    if ($Element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke(); return }
    if ($Element.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { $pattern.Toggle(); return }
    throw 'Studio Terminal QA target does not have an invocation pattern.'
}
function Invoke-Control([string]$Id) { Invoke-Element (Control $Id) }
function Row([string]$FileLabel) {
    $list = Control 'StudioProjectList'
    if (!$list) { return }
    foreach ($match in (Find-Elements $list ([System.Windows.Automation.AutomationElement]::NameProperty) $FileLabel)) {
        $element = $match
        for ($i = 0; $i -lt 5 -and $element -and !$element.Equals($list); $i++) {
            $select = $null
            if ($element.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$select)) {
                return @{ element = $element; selection = $select }
            }
            $element = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($element)
        }
    }
}
function Select-Row([string]$FileLabel) {
    $selected = Await-State "the fixture row $FileLabel" { Row $FileLabel }
    $selected.selection.Select()
    Await-State "selection of $FileLabel" { (Row $FileLabel).selection.Current.IsSelected } | Out-Null
}
function Draft-Button([string]$Label) {
    Find-Elements $root ([System.Windows.Automation.AutomationElement]::NameProperty) $Label |
        Where-Object { $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button } | Select-Object -First 1
}
function Open-Project([string]$Path) {
    # Scoped UIA can invoke the button while the main window is not active. The
    # owned picker below must still be foreground before any input is sent.
    Invoke-Control 'StudioChoose'
    $dialog = [IntPtr](Await-State 'same-process native picker owned by Studio Terminal QA' {
        $w = [Makaw.QA.FolderPickerProbe]::FindOwned($hwnd)
        if ($w -ne [IntPtr]::Zero) { $w }
    } 25)
    if ($Path) { [Makaw.QA.FolderPickerProbe]::SelectFolder($hwnd, $dialog, $Path) }
    else {
        if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $dialog) { throw 'Owned picker is not foreground; cancel not sent.' }
        if (![Makaw.QA.NativeProbe]::Close($dialog)) { throw 'Could not close only the owned picker.' }
    }
    Await-State 'owned folder picker closes' { ![Makaw.QA.FolderPickerProbe]::IsWindow($dialog) } 20 | Out-Null
}
function Editor-Value {
    $editor = Control 'StudioEditor'
    if ($editor) { $editor.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern) }
}
function Normalize([string]$Text) { $Text.Replace("`r`n", "`n").Replace("`r", "`n") }
function Edit-Draft([string]$Text) {
    (Editor-Value).SetValue($Text)
    Await-State 'editable dirty buffer with exact draft' { (Enabled 'StudioSave') -and (Normalize (Editor-Value).Current.Value) -ceq (Normalize $Text) } | Out-Null
}

function Value([string]$Id) { (Control $Id).GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern) }
function Output-Text { (Value 'TerminalOutput').Current.Value }
function Send-FocusedKey([string]$Id, [ValidateSet('Toggle','Interrupt','Close','Enter','Save','Up')][string]$Key) {
    if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $hwnd) {
        $result.standardForegroundRequest = [Makaw.QA.FolderPickerProbe]::SetForegroundWindow($hwnd)
        Await-State 'operator foreground of this exact Studio Terminal QA window; no keys sent while it is inactive' {
            [Makaw.QA.FolderPickerProbe]::Foreground() -eq $hwnd
        } 15 | Out-Null
    }
    $target = Control $Id
    if (!$target -or !$target.Current.IsEnabled) { throw "Missing enabled focus target $Id." }
    $target.SetFocus()
    Await-State "exact focus for $Key on $Id" {
        $f = [System.Windows.Automation.AutomationElement]::FocusedElement
        $f -and $f.Current.ProcessId -eq $proc.Id -and $f.Equals($target)
    } 5 | Out-Null
    $sent = switch ($Key) {
        Toggle    { [Makaw.QA.StudioInputProbe]::SendTerminalToggle($hwnd, $proc.Id) }
        Interrupt { [Makaw.QA.StudioInputProbe]::SendTerminalInterrupt($hwnd, $proc.Id) }
        Close     { [Makaw.QA.StudioInputProbe]::SendTerminalClose($hwnd, $proc.Id) }
        Enter     { [Makaw.QA.StudioInputProbe]::SendEnter($hwnd, $proc.Id) }
        Save      { [Makaw.QA.StudioInputProbe]::SendSave($hwnd, $proc.Id) }
        Up        { [Makaw.QA.StudioInputProbe]::SendUp($hwnd, $proc.Id) }
    }
    if (!$sent) { throw "Keyboard guard refused $Key." }
}
function Type-Command([string]$Line) {
    $value = Value 'TerminalCommand'
    if ($value.Current.IsReadOnly) { throw 'The native command field is read-only.' }
    $value.SetValue($Line)
    Await-State 'a deliberate unsubmitted command in the native field' { (Enabled 'TerminalRun') -and (Value 'TerminalCommand').Current.Value -ceq $Line } | Out-Null
}
function Submit-Command([string]$Line, [switch]$Keyboard) {
    Type-Command $Line
    if ($Keyboard) { Send-FocusedKey 'TerminalCommand' Enter } else { Invoke-Control 'TerminalRun' }
    Await-State 'submitted command field clears' { (Value 'TerminalCommand').Current.Value -ceq '' } | Out-Null
}
function Expect-Output([string]$Needle) {
    Await-State "real output $Needle" { (Output-Text).Contains($Needle, [StringComparison]::Ordinal) } 20 | Out-Null
}
function Children([int]$Owner) { Get-CimInstance Win32_Process -Filter "ParentProcessId = $Owner AND Name = 'powershell.exe'" }
function Open-Shell([string]$ExpectedRoot) {
    Invoke-Control 'TerminalNew'
    Await-State 'explicit PowerShell start and scoped working directory display' {
        (Control 'TerminalState' 'PowerShell running') -and (Control 'TerminalDirectory' "Starting folder: $ExpectedRoot") -and (Enabled 'TerminalClose')
    } 25 | Out-Null
    Expect-Output ('PS ' + $ExpectedRoot + '>')
    $windowsShell = [IO.Path]::Combine([Environment]::SystemDirectory, 'WindowsPowerShell', 'v1.0', 'powershell.exe')
    $owned = @(Children $proc.Id)
    if ($owned.Count -ne 1 -or $owned[0].ExecutablePath -ine $windowsShell) { throw 'Explicit start did not create exactly one system PowerShell owned by the QA app.' }
    $shell = Get-Process -Id $owned[0].ProcessId; $null = $shell.Handle
    return $shell
}
function Resize-Window([int]$Width) {
    if (![Makaw.QA.NativeProbe]::Resize($hwnd,$Width)) { throw "Could not resize to $Width DIP." }
    Await-State "$Width DIP and both panes in the window" {
        $r = [Makaw.QA.NativeProbe]::Bounds($hwnd)
        if ([Math]::Abs($r[2] - [Math]::Round($Width * $result.dpi / 96.0)) -gt 3) { return }
        foreach ($id in 'StudioProjectList','StudioEditor','TerminalCommand','TerminalOutput') {
            $e = Control $id; if (!$e) { return }
            $b = $e.Current.BoundingRectangle
            if ($b.Width -le 0 -or $b.Height -le 0 -or $b.Left -lt $r[0] -or $b.Top -lt $r[1] -or
                $b.Right -gt $r[0] + $r[2] + 1 -or $b.Bottom -gt $r[1] + $r[3] + 1) { return }
        }
        $true
    } | Out-Null
    Start-Sleep -Milliseconds 450 # Allow WinUI layout and the coalesced ConPTY viewport update.
}
function Get-Viewport([string]$Tag) {
    Submit-Command "[Console]::WriteLine(('{0}:{1}x{2}' -f '$Tag',[Console]::WindowWidth,[Console]::WindowHeight))"
    Await-State 'actual ConPTY columns and rows from the PowerShell process' {
        $match = [regex]::Match((Output-Text), [regex]::Escape($Tag) + ':(\d+)x(\d+)')
        if ($match.Success) { [pscustomobject]@{ columns = [int]$match.Groups[1].Value; rows = [int]$match.Groups[2].Value } }
    } 20
}
function Expect-Draft {
    (Enabled 'StudioSave') -and (Normalize (Editor-Value).Current.Value) -ceq (Normalize $draft) -and (Sha $file) -ceq $fileHash
}
function Check-TreeExited($Shell,$Child) {
    if (!$Shell.WaitForExit(8000) -or !$Child.WaitForExit(8000)) { throw 'Owned PowerShell or detached child remained active.' }
}
function Start-OwnedChild($Shell) {
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes('[Threading.Thread]::Sleep(120000)'))
    Submit-Command ('$p=New-Object Diagnostics.ProcessStartInfo; $p.FileName=Join-Path $PSHOME powershell.exe; $p.Arguments="-NoLogo -NoProfile -NonInteractive -EncodedCommand ' + $encoded + '"; $p.UseShellExecute=$false; $p.CreateNoWindow=$true; $c=[Diagnostics.Process]::Start($p); [Console]::WriteLine(("WD3C_CHILD:"+$c.Id))')
    $childPid = Await-State 'detached child PID from PowerShell' {
        $match = [regex]::Matches((Output-Text), 'WD3C_CHILD:(\d+)') | Select-Object -Last 1
        if ($match) { [int]$match.Groups[1].Value }
    } 20
    if (!(@(Children $Shell.Id) | Where-Object ProcessId -EQ $childPid)) { throw 'Fixture child is not owned by the selected PowerShell.' }
    $child = Get-Process -Id $childPid; $null = $child.Handle
    return $child
}

try {
    $build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $registration = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    $activeMarker = if ($failedStartup) { $profile } else { $registration.profile }
    $manifest = Join-Path $app 'AppxManifest.xml'; [xml]$manifestXml = Get-Content -LiteralPath $manifest -Raw
    if (!$pkg -or $pkg.InstallLocation -ine $app -or !$pkg.IsDevelopmentMode -or $pkg.Status -ne 'Ok' -or
        $pkg.PackageFullName -cne $registration.packageFullName -or !$registration.originalRegistrationsAndPdfHandlerUnchanged -or
        $manifestXml.Package.Identity.Name -cne $identity -or $manifestXml.SelectNodes("//*[local-name()='Extensions']").Count -ne 0 -or
        $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
        (Sha $manifest) -cne $build.sourceFileSha256.'packaging\AppxManifest.StudioTerminal.xml' -or (Sha $exe) -cne $build.exeSha256 -or
        (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or (Sha $build.package) -cne $build.msixSha256 -or
        [IO.File]::ReadAllText($marker) -cne $activeMarker -or $registration.profile -notlike 'D:\Makaw-QA\*') {
        throw 'Use the exact association-free registered Studio Terminal QA payload and its separate D: profile.'
    }
    foreach ($scope in 'Process','User','Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'QA profile override is set.' }
    }
    if (![Environment]::UserInteractive -or (Get-Process -Id $PID).SessionId -eq 0 -or (!$failedStartup -and (Preview-Processes))) {
        throw 'Use the interactive desktop with Studio Terminal QA closed.'
    }
    $result.package = $pkg.PackageFullName; $result.msixSha256 = $build.msixSha256; $result.applicationSha256 = $build.applicationSha256
    $before = Get-Preservation
    Add-Type -Path (Join-Path $repo 'desktop\windows\qa\NativeProbe.cs')
    Add-Type -Path (Join-Path $repo 'tool\qa\windows_files\FolderPickerProbe.cs')
    Add-Type -Path (Join-Path $repo 'tool\qa\windows_studio\StudioInputProbe.cs')
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $replaced = Join-Path $fixtureRun 'Replaced project'; $parked = Join-Path $fixtureRun 'Parked original'
    foreach ($path in $replaced,$parked) {
        if ([IO.Path]::GetFullPath($path) -cne $path -or (Split-Path -Parent $path) -ine $fixtureRun) { throw 'Unexpected replacement fixture path.' }
    }
    $file = Join-Path $child 'Notes é.txt'; $otherFile = Join-Path $alternate 'Keep Ω.md'
    $result.phase = 'exact installed startup without a shell'
    if ($failedStartup) {
        $candidate = Get-Process -Id $failedStartup.appPid
        $started = [datetimeoffset]::Parse([string]$failedStartup.startedAt)
        if ($failedStartup.package -cne $pkg.PackageFullName -or $failedStartup.applicationSha256 -cne $build.applicationSha256 -or
            $failedStartup.msixSha256 -cne $build.msixSha256 -or $candidate.Path -ine $exe -or
            $candidate.StartTime -lt $started.LocalDateTime.AddSeconds(-2) -or
            $candidate.StartTime -gt [datetimeoffset]::Parse([string]$failedStartup.finishedAt).LocalDateTime -or
            (Test-Path -LiteralPath $parked) -or !(Test-Path -LiteralPath $replaced -PathType Container) -or
            [IO.File]::ReadAllText($file) -cne "One`r`nTwo Ω" -or [IO.File]::ReadAllText($otherFile) -cne "# Another project`n") {
            throw 'Existing process, receipt or generated fixtures do not match the untouched startup checkpoint.'
        }
        $result.resumedFrom = $priorReceipt
        # The registrar creates this marker with WriteAllText and no BOM.
        $originalMarker = [Text.Encoding]::UTF8.GetBytes($registration.profile)
        $markerHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($originalMarker)).ToLowerInvariant()
        $changedMarker = $true
    } else {
        [IO.Directory]::CreateDirectory($child) | Out-Null
        [IO.Directory]::CreateDirectory($alternate) | Out-Null
        [IO.Directory]::CreateDirectory($replaced) | Out-Null
        [IO.File]::WriteAllText($file, "One`r`nTwo Ω", [Text.UTF8Encoding]::new($true, $true))
        [IO.File]::WriteAllText($otherFile, "# Another project`n")
        $originalMarker = [IO.File]::ReadAllBytes($marker); $markerHash = Sha $marker
        [IO.File]::WriteAllText($marker, $profile); $changedMarker = $true
        $activatedPid = [Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw')
        $result.activationPid = $activatedPid
        # Activation can return before Process.Path is readable. Accept only the
        # returned PID, in our Windows session, once its full path is available.
        $expectedSession = (Get-Process -Id $PID).SessionId
        $candidate = Await-State 'activation PID to expose the exact staged executable and session' {
            $p = Get-Process -Id $activatedPid -ErrorAction SilentlyContinue
            if ($p -and !$p.HasExited -and $p.Path -ieq $exe -and $p.SessionId -eq $expectedSession) { $p }
        } 45
    }
    $fileHash = Sha $file; $otherHash = Sha $otherFile; $draft = "Unsaved draft δ`r`nMust survive terminal work."
    if ($candidate.Path -ine $exe -or $candidate.SessionId -ne (Get-Process -Id $PID).SessionId) { throw 'Activation returned an unexpected process.' }
    $proc = $candidate; $null = $proc.Handle; $result.appPid = $proc.Id
    $hwnd = [IntPtr](Await-State 'exact new Studio Terminal QA app window' {
        $proc.Refresh()
        if ($proc.HasExited) { throw 'Studio Terminal QA exited before opening Studio.' }
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($proc.MainWindowHandle) -eq $proc.Id) { $proc.MainWindowHandle }
    } 180)
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
    $result.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($hwnd)
    Await-State 'direct Studio while Terminal is hidden' { (Control 'StudioEditorEmpty') -and (Control 'StudioProjectRoot' 'No project open') -and (Enabled 'StudioTerminalToggle') -and !(Control 'TerminalDock') } | Out-Null
    # Validate the native toolbar before requesting any keyboard input. This also
    # keeps startup/authorization evidence when Windows declines foreground.
    Invoke-Control 'StudioTerminalToggle'
    Await-State 'empty dock with no project and no runnable operations' {
        (Control 'TerminalState' 'No PowerShell session') -and !(Enabled 'TerminalNew') -and !(Enabled 'TerminalRun') -and !(Enabled 'TerminalClose')
    } | Out-Null
    if (@(Children $proc.Id).Count) { throw 'A shell started without explicit permission.' }
    $result.checks += 'Exact installed WinUI frame; the native toolbar opened an empty dock and no PowerShell started.'

    $result.phase = 'replaced root denied, then picker recovery'
    Open-Project $replaced
    Await-State 'original authorized fixture' { (Control 'StudioProjectRoot' $replaced) -and (Enabled 'TerminalNew') } | Out-Null
    [IO.Directory]::Move($replaced, $parked); [IO.Directory]::CreateDirectory($replaced) | Out-Null
    Invoke-Control 'TerminalNew'
    Await-State 'replacement denied with a real recovery action' {
        (Control 'TerminalState' 'Project folder changed. Reopen it before starting PowerShell.') -and (Enabled 'TerminalNew') -and !(Enabled 'TerminalRun')
    } | Out-Null
    if (@(Children $proc.Id).Count -or (Test-Path -LiteralPath (Join-Path $profile 'terminal-scratch'))) { throw 'The stale project started a shell or initialized scratch.' }
    Open-Project $fixture
    Await-State 'new exact authorized Unicode project' { (Control 'StudioProjectRoot' $fixture) -and (Enabled 'TerminalNew') } | Out-Null
    if (@(Children $proc.Id).Count) { throw 'Picking an authorized project started a shell implicitly.' }
    $result.checks += 'A same-path project replacement was denied without launching a process; the owned picker recovered to the intended Unicode project.'

    $result.phase = 'deliberate shell, root not Explorer subfolder, Unicode and editor separation'
    Select-Row 'src files'; Invoke-Control 'StudioOpenSelected'
    Await-State 'fixture subfolder' { (Control 'StudioFolderPath' 'src files') -and (Row 'Notes é.txt') } | Out-Null
    Select-Row 'Notes é.txt'; Invoke-Control 'StudioOpenSelected'
    Await-State 'fixture editor' { Control 'StudioEditor' } | Out-Null
    Edit-Draft $draft
    $shell = Open-Shell $fixture; $result.shellPid = $shell.Id
    $firstLine = "[Console]::WriteLine(('WD3C_ROOT:'+(Get-Location).ProviderPath)); [Console]::WriteLine(('WD3C_Ω'+'-OK'))"
    Type-Command $firstLine
    if (!$ControlsOnly) { Send-FocusedKey 'TerminalCommand' Save; Start-Sleep -Milliseconds 500 }
    if (!(Expect-Draft) -or (Output-Text).Contains('WD3C_Ω-OK') -or (Value 'TerminalCommand').Current.Value -cne $firstLine) {
        throw 'Terminal typing or Ctrl+S executed input, changed the command or saved the editor.'
    }
    if ($ControlsOnly) { Invoke-Control 'TerminalRun' } else { Send-FocusedKey 'TerminalCommand' Enter }
    Expect-Output ('WD3C_ROOT:' + $fixture)
    Expect-Output 'WD3C_Ω-OK'
    if (!(Expect-Draft) -or $shell.HasExited) { throw 'Terminal input affected the editor or session.' }
    $result.cwd = $fixture
    $result.checks += 'Explicit New PowerShell started only the system shell in the actual selected project root, not the browsed subfolder. ' + $(
        if ($ControlsOnly) { 'Unicode and Send round-tripped without modifying the draft.' }
        else { 'Unicode and Enter round-tripped; scoped Ctrl+S did not save.' })

    $result.phase = 'same session, draft and transcript on toggle and workspace switch'
    if ($ControlsOnly) { Invoke-Control 'StudioTerminalToggle' } else { Send-FocusedKey 'TerminalCommand' Toggle }
    Await-State 'dock hidden while the unsaved draft and exact shell remain' { !(Control 'TerminalOutput') -and (Expect-Draft) -and !$shell.HasExited } | Out-Null
    if ($ControlsOnly) { Invoke-Control 'StudioTerminalToggle' } else { Send-FocusedKey 'StudioEditor' Toggle }
    Expect-Output 'WD3C_Ω-OK'
    Invoke-Control 'HomeNavigation'
    Await-State 'same-window Home without killing the shell' { (Enabled 'HomeOpenFile') -and !$shell.HasExited } | Out-Null
    Invoke-Control 'StudioNavigation'
    Await-State 'returned to Studio and same transcript' { (Expect-Draft) -and (Output-Text).Contains('WD3C_Ω-OK') -and !(Enabled 'TerminalNew') } | Out-Null
    Submit-Command '[Console]::WriteLine(("WD3C_PID:"+$PID))'
    Expect-Output ('WD3C_PID:' + $shell.Id)
    $result.checks += $(if ($ControlsOnly) { 'Toolbar' } else { 'Ctrl+`' }) + ' hide/show and Home → Studio retained the same live PID, transcript, selected file and dirty draft.'

    $result.phase = 'responsive window and viewport resize'
    Resize-Window 700
    $narrow = Get-Viewport 'WD3C_NARROW'
    Resize-Window 1280
    $wide = Get-Viewport 'WD3C_WIDE'
    if ($wide.columns -le $narrow.columns) { throw 'Widening the native window did not change the actual PTY columns.' }
    $result.viewports = @{ narrow = $narrow; wide = $wide }
    $resizeCheck = '700/1280 DIP layouts retained editor and dock; native window resizing changed actual PTY columns.'
    if (!$ControlsOnly) {
        Send-FocusedKey 'TerminalSplitter' Up
        Send-FocusedKey 'TerminalSplitter' Up
        Start-Sleep -Milliseconds 450
        $tall = Get-Viewport 'WD3C_TALL'
        if ($tall.rows -le $wide.rows -or !(Expect-Draft)) { throw 'The keyboard splitter did not change the actual PTY rows or changed the draft.' }
        $result.viewports.expandedDock = $tall
        $resizeCheck += ' The keyboard splitter changed actual PTY rows.'
    }
    $result.checks += $resizeCheck

    $result.phase = 'interrupt a real command and recover in the same session'
    Submit-Command 'try { [Console]::WriteLine(("WD3C_"+"BUSY")); Start-Sleep -Seconds 120; [Console]::WriteLine(("WD3C_"+"FINISHED")) } finally { [Console]::WriteLine(("WD3C_"+"FINALLY")) }'
    Expect-Output 'WD3C_BUSY'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    if ($ControlsOnly) { Invoke-Control 'TerminalInterrupt' } else { Send-FocusedKey 'TerminalCommand' Interrupt }
    Expect-Output 'WD3C_FINALLY'
    $result.interruptMs = $clock.ElapsedMilliseconds
    Submit-Command '[Console]::WriteLine(("WD3C_RECOVERED:"+$PID))' -Keyboard:(!$ControlsOnly)
    Expect-Output ('WD3C_RECOVERED:' + $shell.Id)
    if ((Output-Text).Contains('WD3C_FINISHED') -or $shell.HasExited -or !(Expect-Draft)) { throw 'Interrupt failed or affected the independent editor.' }
    $result.checks += if ($ControlsOnly) { 'Interrupt stopped an active sleep and Send ran another command in the same shell.' }
        else { 'Terminal-focused Ctrl+C interrupted an active sleep and a subsequent Enter command succeeded in the same shell.' }

    $result.phase = 'real exit, retained transcript and deliberate new session'
    Submit-Command 'exit 17'
    Await-State 'normal exit code and explicit restart action' {
        (Control 'TerminalState' 'PowerShell exited with code 17.') -and !(Enabled 'TerminalClose') -and (Enabled 'TerminalNew') -and $shell.HasExited
    } 20 | Out-Null
    if (!(Expect-Draft) -or !(Output-Text).Contains('WD3C_FINALLY') -or @(Children $proc.Id).Count) { throw 'Exit lost evidence or restarted prematurely.' }
    $result.normalExitCode = $shell.ExitCode
    if ($result.normalExitCode -ne 17) { throw 'The native process exit code disagreed with the session status.' }
    $shell2 = Open-Shell $fixture
    if ($shell2.Id -eq $shell.Id -or (Output-Text).Contains('WD3C_FINALLY')) { throw 'The deliberate retry reused a dead session or stale transcript.' }
    $result.checks += 'Normal exit 17 was shown with its transcript and no automatic restart; explicit New PowerShell began a fresh shell.'

    $result.phase = 'project switch never retargets a running shell; closing cleans its job'
    Open-Project $alternate
    Invoke-Element (Await-State 'Keep editing on proposed project switch' { Draft-Button 'Keep editing' })
    Await-State 'project switch cancellation retains exact draft and running session' { (Expect-Draft) -and !$shell2.HasExited } | Out-Null
    Open-Project $alternate
    Invoke-Element (Await-State 'explicit discard for a deliberate project switch' { Draft-Button 'Discard draft' })
    Await-State 'new Studio project but old shell scope displayed' {
        (Control 'StudioProjectRoot' $alternate) -and (Control 'TerminalDirectory' "Starting folder: $fixture") -and
            (Control 'TerminalState' 'PowerShell running · started in a different project') -and !(Enabled 'TerminalNew')
    } | Out-Null
    Submit-Command '[Console]::WriteLine(("WD3C_UNMOVED:"+(Get-Location).ProviderPath))'
    Expect-Output ('WD3C_UNMOVED:' + $fixture)
    Select-Row 'Keep Ω.md'; Invoke-Control 'StudioOpenSelected'
    Await-State 'alternate editor mapped' { Control 'StudioEditor' } | Out-Null
    $altDraft = "Retain this independent draft η`n"
    Edit-Draft $altDraft
    $descendant = Start-OwnedChild $shell2
    $result.focusedClose = @{ shell = $shell2.Id; detachedChild = $descendant.Id }
    if ($ControlsOnly) { Invoke-Control 'TerminalClose' } else { Send-FocusedKey 'TerminalCommand' Close }
    Await-State 'only the targeted terminal closes, without any editor prompt' {
        (Control 'TerminalState' 'PowerShell session closed.') -and (Enabled 'TerminalNew') -and (Enabled 'StudioSave') -and
        (Normalize (Editor-Value).Current.Value) -ceq $altDraft -and !(Draft-Button 'Discard draft')
    } | Out-Null
    Check-TreeExited $shell2 $descendant
    $result.checks += 'Cancel preserved the first draft; deliberate project switch left the running cwd unchanged. ' + $(
        if ($ControlsOnly) { 'Close session' } else { 'Terminal-focused Ctrl+W' }) + ' cleaned the shell and detached child, not the new editor draft.'

    $result.phase = 'close cancellation, normal app exit, child cleanup and integrity'
    $shell3 = Open-Shell $alternate
    $descendant2 = Start-OwnedChild $shell3
    $result.appClose = @{ shell = $shell3.Id; detachedChild = $descendant2.Id }
    if (![Makaw.QA.NativeProbe]::Close($hwnd)) { throw 'Could not post close to exact fixture app.' }
    Invoke-Element (Await-State 'Keep editing on dirty window close' { Draft-Button 'Keep editing' })
    Await-State 'app and its job retained when closing is cancelled' {
        (Enabled 'StudioSave') -and (Normalize (Editor-Value).Current.Value) -ceq $altDraft -and !$shell3.HasExited -and !$descendant2.HasExited
    } | Out-Null
    if (![Makaw.QA.NativeProbe]::Close($hwnd)) { throw 'Could not repeat close on exact fixture app.' }
    Invoke-Element (Await-State 'explicit discard on fixture exit' { Draft-Button 'Discard draft' })
    if (!$proc.WaitForExit(20000) -or $proc.ExitCode -ne 0) { throw 'The fixture window did not exit normally.' }
    Check-TreeExited $shell3 $descendant2
    $result.appExitCode = $proc.ExitCode
    if ((Sha $file) -cne $fileHash -or (Sha $otherFile) -cne $otherHash -or
        @(Get-ChildItem -LiteralPath $fixture,$alternate -Recurse -Force -File).Count -ne 2) { throw 'Source, sibling or scratch integrity check failed.' }
    $result.finalSourceHashes = @{ originalProject = $fileHash; alternateProject = $otherHash }
    $result.checks += 'Dirty app-close Cancel preserved the draft and owned tree; explicit discard closed the app and both owned processes. Both disposable project files retained their exact original bytes.'
    $result.passed = $result.checks.Count -eq $result.expectedChecks
} catch {
    $result.failure = $_.Exception.Message
    if ($root -and $proc -and !$proc.HasExited) {
        try {
            $result.controlsAtFailure = @(foreach ($id in 'StudioProjectRoot','StudioBufferState','StudioEditor','TerminalState','TerminalDirectory','TerminalNew','TerminalRun','TerminalClose') {
                $e = Control $id; if ($e) { [ordered]@{ id = $id; name = $e.Current.Name; enabled = $e.Current.IsEnabled } }
            })
            if (Control 'TerminalOutput') { $result.fixtureTranscriptAtFailure = Output-Text }
        } catch { $result.inspectFailure = $_.Exception.Message }
    }
    throw
} finally {
    try {
        if ($proc -and !$proc.HasExited -and $hwnd -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($hwnd) -eq $proc.Id) {
            $owned = [Makaw.QA.FolderPickerProbe]::FindOwned($hwnd)
            if ($owned -ne [IntPtr]::Zero) {
                $null = [Makaw.QA.NativeProbe]::Close($owned)
                Await-State 'exact owned picker cleanup' { ![Makaw.QA.FolderPickerProbe]::IsWindow($owned) } 10 | Out-Null
            }
            if ([IO.File]::ReadAllText($marker) -ceq $profile) {
                $clock = [Diagnostics.Stopwatch]::StartNew()
                while (!$proc.HasExited -and $clock.Elapsed.TotalSeconds -lt 15) {
                    $null = [Makaw.QA.NativeProbe]::Close($hwnd)
                    Start-Sleep -Milliseconds 250
                    if ($root -and !$proc.HasExited -and ($discard = Draft-Button 'Discard draft')) { Invoke-Element $discard }
                    if (!$proc.HasExited) { $null = $proc.WaitForExit(950) }
                }
            }
            if (!$proc.HasExited) { throw 'Close only the exact Studio Terminal QA window normally; no process was killed.' }
        }
        if ($changedMarker) {
            Await-State 'exact fixture instance exit' { !(Preview-Processes) } 8 | Out-Null
            if ([IO.File]::ReadAllText($marker) -cne $profile) { throw 'Studio Terminal QA is active or its marker changed; do not overwrite.' }
            [IO.File]::WriteAllBytes($marker, $originalMarker)
            $result.operatorMarkerRestored = (Sha $marker) -ceq $markerHash
            $result.otherPackagesAndPdfHandlersUnchanged = (Get-Preservation) -ceq $before
            if (!$result.operatorMarkerRestored -or !$result.otherPackagesAndPdfHandlersUnchanged) { throw 'Isolation check failed.' }
        }
        if ($result.passed) { $result.phase = 'complete' }
    } catch { $result.passed = $false; $result.cleanupIssue = $_.Exception.Message; throw }
    finally {
        $result.finishedAt = (Get-Date).ToString('o')
        $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $run 'terminal-ui.json') -Encoding utf8
    }
}
