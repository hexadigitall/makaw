#Requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ArtifactDirectory,
    [Parameter(Mandatory)] [string]$RunDirectory,
    [switch]$RecoveryBaseline,
    [switch]$FocusProof,
    [switch]$VerifyFocusReturn,
    [switch]$RequireMediumIntegrity
)

$ErrorActionPreference = 'Stop'
if ($RecoveryBaseline -and ($VerifyFocusReturn -or $FocusProof)) { throw 'Focus verification requires an AppWindow picker artifact.' }
$env:TEMP = 'D:\Makaw-QA\tmp'
$env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
$runParent = (Resolve-Path -LiteralPath (Split-Path -Parent $run)).Path
if ($stage -notlike 'D:\Makaw-QA\*' -or ($runParent -ine 'D:\Makaw-QA' -and $runParent -notlike 'D:\Makaw-QA\*') -or
    (Test-Path -LiteralPath $run) -or $run.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Use the Reader Picker QA stage and a fresh sibling run on D:\Makaw-QA.'
}
[IO.Directory]::CreateDirectory($run) | Out-Null
$log = Join-Path $run 'reader-picker.json'
$app = Join-Path $stage 'app'
$exe = Join-Path $app 'Makaw.Desktop.exe'
$marker = Join-Path $app 'qa-profile.txt'
$profile = Join-Path $run 'profile'
$packageName, $sourceManifest = if ($RecoveryBaseline) {
    'Hexadigitall.Makaw.DesktopReaderRecoveryQA', 'packaging\AppxManifest.ReaderRecovery.xml'
} elseif ($FocusProof) {
    'Hexadigitall.Makaw.DesktopReaderPickerFocusQA', 'packaging\AppxManifest.ReaderPickerFocus.xml'
} else {
    'Hexadigitall.Makaw.DesktopReaderPickerQA', 'packaging\AppxManifest.ReaderPicker.xml'
}
$process = $null
$handle = [IntPtr]::Zero
$markerWritten = $false
$original = $null
$dialog = [IntPtr]::Zero
$result = [ordered]@{
    scope = 'Association-free development artifact; targeted UI Automation and owned native picker controls only, not physical input, rendering, Narrator, signed install or release qualification.'
    startedAt = (Get-Date).ToString('o'); phase = 'preflight'; passed = $false; pickerRuns = @()
    requireMediumIntegrity = [bool]$RequireMediumIntegrity; verifyFocusReturn = [bool]$VerifyFocusReturn
}

function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Staged-Processes { Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe }
function Original-State {
    $originalPackage = Get-AppxPackage -Name 'Hexadigitall.Makaw.DesktopQA'
    $choice = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
    $state = [ordered]@{ defaultPdfProgId = $choice }
    if ($originalPackage) {
        $dir = $originalPackage.InstallLocation
        $state.package = $originalPackage.PackageFullName
        $state.manifestSha256 = Sha (Join-Path $dir 'AppxManifest.xml')
        $state.markerSha256 = Sha (Join-Path $dir 'qa-profile.txt')
        $state.pdfProgId = [Makaw.QA.NativeProbe]::PdfHandler($originalPackage.PackageFamilyName + '!Makaw')
        $state.runningPids = @(Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue |
            Where-Object Path -IEQ (Join-Path $dir 'Makaw.Desktop.exe') | Select-Object -ExpandProperty Id | Sort-Object)
    }
    $state
}
function Wait-For([string]$Label, [scriptblock]$Check, [int]$TimeoutSeconds = 18) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $found = & $Check; if ($found) { return $found } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt $TimeoutSeconds)
    throw "Timed out waiting for $Label."
}
function Control($Root, [string]$Id, [string]$Name = '', $Type = $null) {
    $a = [System.Windows.Automation.AutomationElement]
    $filters = [Collections.Generic.List[System.Windows.Automation.Condition]]::new()
    $filters.Add([System.Windows.Automation.PropertyCondition]::new($a::AutomationIdProperty, $Id))
    if ($Name) { $filters.Add([System.Windows.Automation.PropertyCondition]::new($a::NameProperty, $Name)) }
    if ($Type) { $filters.Add([System.Windows.Automation.PropertyCondition]::new($a::ControlTypeProperty, $Type)) }
    $condition = if ($filters.Count -eq 1) { $filters[0] } else { [System.Windows.Automation.AndCondition]::new($filters.ToArray()) }
    $n = $Root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
    if ($n -and !$n.Current.IsOffscreen -and $n.Current.ProcessId -eq $Root.Current.ProcessId) { $n }
}
function Ready($Root, [string]$Id) {
    $n = Control $Root $Id
    $n -and $n.Current.IsEnabled
}
function Invoke-Button($Button) {
    if (!$Button -or !$Button.Current.IsEnabled) { throw 'Expected targeted button is not enabled.' }
    $Button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Is-Page([string]$Title, [int]$Number) {
    # The raster element can be outside the scroll viewport. Check the visible
    # page indicator and title; SQLite checks the persisted page independently.
    (Control $root 'ReaderTitle' $Title) -and (Control $root 'PageStatus' "Page $Number of 2") -and
        (Ready $root 'DocumentsOpenFile')
}
function Picker([string]$Command, [string]$Selection = '') {
    $record = [ordered]@{ command = $Command; action = if ($Selection) { 'Select synthetic PDF' } else { 'Cancel' }; completed = $false }
    $result.pickerRuns += $record
    # An activated WinUI window may not be foreground (e.g. when the runner is hidden).
    # Invoke the verified app's control by UIA, never via global input. Only an
    # exact owned foreground dialog can receive file selection or Cancel.
    $record.readerForegroundAtInvoke = [Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $handle
    if ($FocusProof -and !$record.readerForegroundAtInvoke) {
        throw 'The exact Reader lost foreground before the command; no picker invoked.'
    }
    $button = Control $root $Command
    $verifyFocus = $VerifyFocusReturn -and !$Selection -and $Command -ceq 'DocumentsOpenFile'
    if ($verifyFocus) {
        if (!$record.readerForegroundAtInvoke -or !$button -or !$button.Current.IsKeyboardFocusable) {
            throw 'Cannot set focus on the owned Documents Open File control; no focus input sent.'
        }
        $button.SetFocus()
        Wait-For 'keyboard focus on Documents Open File' {
            [Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $handle -and (Control $root $Command).Current.HasKeyboardFocus
        } | Out-Null
        $record.focusBefore = $Command
    }
    Invoke-Button $button
    try {
        $script:dialog = [IntPtr](Wait-For 'a foreground native picker owned by this exact Reader window' {
            if ((Ready $root $Command) -and (Control $root 'ReaderIssue')) {
                throw 'Reader displayed an operation warning instead of an owned picker.'
            }
            $owned = [Makaw.QA.PickerProbe]::OwnedForeground($handle)
            if ($owned -ne [IntPtr]::Zero) {
                $record.ownedForegroundClass = [Makaw.QA.PickerProbe]::ClassName($owned)
                if ($record.ownedForegroundClass -ceq '#32770') { $owned }
            }
        })
    } catch {
        $active = [Makaw.QA.NativeProbe]::GetForegroundWindow()
        $activePid = [Makaw.QA.PickerProbe]::WindowPid($active)
        $record.readerStillForeground = $active -eq $handle
        $record.readerEnabledNative = [Makaw.QA.PickerProbe]::IsWindowEnabled($handle)
        $record.readerCommandEnabled = Ready $root $Command
        $record.readerIssueVisible = [bool](Control $root 'ReaderIssue')
        if ($record.readerIssueVisible) {
            # Capture only constant app-generated warning strings, not arbitrary labels or user values.
            foreach ($message in @("Makaw couldn’t complete this PDF operation. Try again, or open a readable PDF without a password.",
                    "Makaw can’t access this file or profile. Check its permissions and try again.",
                    "Windows couldn’t open the file picker. Try again, or drop a PDF here from Explorer.")) {
                $match = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,
                    [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty, $message))
                if ($match -and !$match.Current.IsOffscreen) { $record.warning = $message; break }
            }
        }
        $record.ownedVisibleClasses = @([Makaw.QA.PickerProbe]::OwnedClasses($handle))
        $activeProc = Get-Process -Id $activePid -ErrorAction SilentlyContinue
        if ($activePid -eq $process.Id -or $activeProc.ProcessName -in @('PickerHost','ApplicationFrameHost','explorer','OpenWith')) {
            $record.foregroundProcess = $activeProc.ProcessName
            $record.foregroundClass = [Makaw.QA.PickerProbe]::ClassName($active)
        }
        throw
    }
    $record.ownedByReaderWindow = $true
    # Windows' shell provider may virtualize the native filename/edit buttons
    # out of the UIA tree. Use only the controls of this verified owned HWND.
    $record.dialogProcess = (Get-Process -Id ([Makaw.QA.PickerProbe]::WindowPid($dialog))).ProcessName
    try {
        if ($Selection) {
            if ($Selection -cnotin @($first, $second) -or (Sha $Selection) -cne $baseline[$Selection]) {
                throw 'Selection is not an unchanged generated fixture.'
            }
            [Makaw.QA.PickerProbe]::SelectFile($handle, $dialog, $Selection)
            $record.selected = [IO.Path]::GetFileName($Selection)
        } else {
            [Makaw.QA.PickerProbe]::Cancel($handle, $dialog)
        }
        $record.inputRoute = 'exact-owned-HWND-dialog-controls'
    } catch {
        $record.nativeChildSchema = @([Makaw.QA.PickerProbe]::DialogControls($handle, $dialog))
        throw
    }
    Wait-For 'picker dismissal and the original Reader window' {
        ![Makaw.QA.PickerProbe]::IsWindow($dialog) -and [Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $handle -and
            !$process.HasExited -and [Makaw.QA.PickerProbe]::WindowPid($handle) -eq $process.Id
    } | Out-Null
    $script:dialog = [IntPtr]::Zero
    $record.completed = $true
    if ($verifyFocus) {
        try {
            Wait-For 'focus returned to the enabled Documents Open File control after Cancel' {
                $target = Control $root $Command
                [Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $handle -and
                    $target -and $target.Current.IsEnabled -and $target.Current.HasKeyboardFocus
            } | Out-Null
            $record.focusReturnedToCommand = $true
        } catch {
            $record.focusReturnedToCommand = $false
            if ([Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $handle) {
                $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
                if ($focused -and $focused.Current.ProcessId -eq $process.Id) {
                    $record.focusAfterControlType = $focused.Current.ControlType.ProgrammaticName
                    $record.focusAfterIsEnabled = $focused.Current.IsEnabled
                }
            }
            throw
        }
    }
}

try {
    $manifestPath = Join-Path $app 'AppxManifest.xml'
    $identity = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    [xml]$manifest = Get-Content -LiteralPath $manifestPath -Raw
    $pkg = Get-AppxPackage -Name $packageName
    if (!$pkg -or $pkg.InstallLocation -ine $app -or !$pkg.IsDevelopmentMode -or $pkg.Status -ne 'Ok' -or
        $manifest.Package.Identity.GetAttribute('Name') -cne $packageName -or
        $manifest.SelectNodes("//*[local-name()='Extensions']").Count -ne 0 -or
        [IO.Path]::GetDirectoryName($identity.package) -ine $stage -or $identity.appDirectory -ine $app -or
        (Sha $exe) -cne $identity.exeSha256 -or (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $identity.applicationSha256 -or
        (Sha $identity.package) -cne $identity.msixSha256 -or (Sha $manifestPath) -cne $identity.sourceFileSha256.$sourceManifest) {
        throw 'Use only the exact already-registered, association-free Reader Picker QA artifact (or opt in to the recovery baseline).'
    }
    foreach ($scope in 'Process', 'User', 'Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'QA profile override must not be set.' }
    }
    if (![Environment]::UserInteractive -or (Get-Process -Id $PID).SessionId -eq 0 -or (Staged-Processes)) {
        throw 'Use the interactive Windows desktop with the target QA Reader closed.'
    }
    $probe = Join-Path $PSScriptRoot 'NativeProbe.cs'
    Add-Type -Path $probe
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
namespace Makaw.QA {
    public static class PickerProbe {
        public static IntPtr OwnedForeground(IntPtr owner) {
            IntPtr active = GetForegroundWindow();
            if (active == IntPtr.Zero || active == owner || !IsWindow(owner) || !IsWindowVisible(active)) return IntPtr.Zero;
            for (IntPtr w = GetWindow(active, 4); w != IntPtr.Zero; w = GetWindow(w, 4)) // GW_OWNER
                if (w == owner) return active;
            return IntPtr.Zero;
        }
        private delegate bool EnumWindow(IntPtr w, IntPtr data);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindow callback, IntPtr data);
        [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr w);
        public static string[] OwnedClasses(IntPtr owner) {
            var found = new System.Collections.Generic.List<string>();
            EnumWindows((active, _) => {
                if (active != owner && IsWindowVisible(active))
                    for (IntPtr w = GetWindow(active, 4); w != IntPtr.Zero; w = GetWindow(w, 4))
                        if (w == owner) { found.Add(ClassName(active)); break; }
                return true;
            }, IntPtr.Zero);
            return found.ToArray();
        }
        private static bool IsTargetDialog(IntPtr owner, IntPtr dialog) =>
            dialog != IntPtr.Zero && OwnedForeground(owner) == dialog && ClassName(dialog) == "#32770" &&
            WindowPid(owner) == WindowPid(dialog);

        private static IntPtr RequireChild(IntPtr parent, int id, string name, IntPtr dialog) {
            IntPtr child = GetDlgItem(parent, id);
            if (child == IntPtr.Zero || GetParent(child) != parent || ClassName(child) != name ||
                WindowPid(child) != WindowPid(dialog) || !IsWindowVisible(child) || !IsWindowEnabled(child))
                throw new InvalidOperationException($"Expected visible owned picker control {name}:{id}.");
            return child;
        }
        private static void Click(IntPtr owner, IntPtr dialog, int id) {
            if (!IsTargetDialog(owner, dialog)) throw new InvalidOperationException("Picker no longer matches the Reader and foreground; no input sent.");
            IntPtr button = RequireChild(dialog, id, "Button", dialog);
            if (SendMessageTimeout(button, 0x00f5, UIntPtr.Zero, IntPtr.Zero, 0x0002, 4000, out _) == IntPtr.Zero && IsWindow(dialog))
                throw new InvalidOperationException("The owned picker did not accept the button click.");
        }
        public static void SelectFile(IntPtr owner, IntPtr dialog, string path) {
            if (!IsTargetDialog(owner, dialog)) throw new InvalidOperationException("Picker no longer matches the Reader and foreground; no file selected.");
            IntPtr outer = RequireChild(dialog, 1148, "ComboBoxEx32", dialog);
            IntPtr combo = RequireChild(outer, 1148, "ComboBox", dialog);
            IntPtr edit = RequireChild(combo, 1148, "Edit", dialog);
            if ((GetWindowLong(edit, -16) & 0x0800) != 0) throw new InvalidOperationException("Picker File name control is read-only.");
            var text = new StringBuilder(path.Length + 1);
            if (SetText(edit, 0x000c, UIntPtr.Zero, path, 0x0002, 4000, out UIntPtr accepted) == IntPtr.Zero || accepted == UIntPtr.Zero ||
                ReadText(edit, 0x000d, (UIntPtr)(path.Length + 1), text, 0x0002, 4000, out _) == IntPtr.Zero || text.ToString() != path)
                throw new InvalidOperationException("Picker did not retain the exact synthetic fixture path; no file selected.");
            Click(owner, dialog, 1); // IDOK, the Open button
        }
        public static void Cancel(IntPtr owner, IntPtr dialog) => Click(owner, dialog, 2); // IDCANCEL
        [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr parent, int id);
        [DllImport("user32.dll", EntryPoint="GetWindowLongW")] private static extern int GetWindowLong(IntPtr target, int index);
        [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW")] private static extern IntPtr SendMessageTimeout(IntPtr target, uint message, UIntPtr w, IntPtr l, uint flags, uint timeout, out UIntPtr result);
        [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW", CharSet=CharSet.Unicode)] private static extern IntPtr SetText(IntPtr target, uint message, UIntPtr w, string l, uint flags, uint timeout, out UIntPtr result);
        [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW", CharSet=CharSet.Unicode)] private static extern IntPtr ReadText(IntPtr target, uint message, UIntPtr w, StringBuilder l, uint flags, uint timeout, out UIntPtr result);
        public static string[] DialogControls(IntPtr owner, IntPtr dialog) {
            var found = new System.Collections.Generic.List<string>();
            if (OwnedForeground(owner) != dialog || ClassName(dialog) != "#32770" || WindowPid(owner) != WindowPid(dialog)) return found.ToArray();
            EnumChildWindows(dialog, (child, _) => {
                if (IsWindowVisible(child) && WindowPid(child) == WindowPid(dialog)) {
                    IntPtr parent = GetParent(child);
                    found.Add($"{ClassName(child)} id={GetDlgCtrlID(child)} parent={ClassName(parent)}:{GetDlgCtrlID(parent)} enabled={IsWindowEnabled(child)}");
                }
                return found.Count < 80;
            }, IntPtr.Zero);
            return found.ToArray();
        }
        [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumWindow callback, IntPtr data);
        [DllImport("user32.dll")] private static extern IntPtr GetParent(IntPtr child);
        [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr child);
        public static string ClassName(IntPtr w) { var s = new StringBuilder(128); GetClassName(w, s, s.Capacity); return s.ToString(); }
        public static uint WindowPid(IntPtr w) { GetWindowThreadProcessId(w, out uint pid); return pid; }
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr w, uint cmd);
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr w);
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr w);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr w);
        [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr w, StringBuilder name, int size);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr w, out uint pid);
    }
}
"@
    Add-Type -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class MakawIntegrity {
    public static int Of(IntPtr process) {
        if (!OpenProcessToken(process, 8, out IntPtr token)) throw new Win32Exception();
        IntPtr buf=IntPtr.Zero;
        try {
            GetTokenInformation(token,25,IntPtr.Zero,0,out int size);
            if(size<=0) throw new Win32Exception();
            buf=Marshal.AllocHGlobal(size);
            if(!GetTokenInformation(token,25,buf,size,out _)) throw new Win32Exception();
            IntPtr sid=Marshal.ReadIntPtr(buf);
            return Marshal.ReadInt32(GetSidSubAuthority(sid,(uint)(Marshal.ReadByte(GetSidSubAuthorityCount(sid))-1)));
        } finally { if(buf!=IntPtr.Zero) Marshal.FreeHGlobal(buf); CloseHandle(token); }
    }
    [DllImport("advapi32.dll",SetLastError=true)] private static extern bool OpenProcessToken(IntPtr process,int access,out IntPtr token);
    [DllImport("advapi32.dll",SetLastError=true)] private static extern bool GetTokenInformation(IntPtr token,int kind,IntPtr info,int len,out int required);
    [DllImport("advapi32.dll")] private static extern IntPtr GetSidSubAuthority(IntPtr sid,uint index);
    [DllImport("advapi32.dll")] private static extern IntPtr GetSidSubAuthorityCount(IntPtr sid);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr h);
}
"@
    $result.runnerIntegrityRid = [MakawIntegrity]::Of((Get-Process -Id $PID).Handle)
    if ($RequireMediumIntegrity -and $result.runnerIntegrityRid -ne 8192) {
        throw 'Automation requires a normal non-elevated (medium-integrity) PowerShell session.'
    }
    $priorBytes = [IO.File]::ReadAllBytes($marker)
    $priorHash = Sha $marker
    $original = Original-State
    $result.originalReaderBefore = $original
    $result.artifact = [ordered]@{ package = $pkg.PackageFullName; installLocation = $app; sourceCommit = $identity.sourceCommit;
        exeSha256 = $identity.exeSha256; assemblySha256 = $identity.applicationSha256; msixSha256 = $identity.msixSha256; manifestSha256 = Sha $manifestPath }
    $result.harnessSha256 = Sha $PSCommandPath
    $result.nativeProbeSha256 = Sha $probe
    $result.profile = $profile
    $fixture = Join-Path $PSScriptRoot 'make_reader_fixture.py'
    $first = Join-Path $run 'Harbour report.pdf'
    $second = Join-Path $run 'Project notes.pdf'
    & py.exe -3 -I -B $fixture $first
    if ($LASTEXITCODE -ne 0) { throw 'First fixture generation failed.' }
    & py.exe -3 -I -B $fixture $second --title 'Project notes' --phrase 'Project marker manganese'
    if ($LASTEXITCODE -ne 0) { throw 'Second fixture generation failed.' }
    $baseline = @{ $first = (Sha $first); $second = (Sha $second) }
    if ($baseline[$first] -ceq $baseline[$second]) { throw 'Fixtures must be distinct.' }
    $result.fixtureSha256 = $baseline
    $backup = Join-Path $run 'previous-qa-profile.txt'
    [IO.File]::WriteAllBytes($backup, $priorBytes)
    [IO.Directory]::CreateDirectory($profile) | Out-Null
    if ((Staged-Processes) -or (Sha $marker) -cne $priorHash -or (Sha $backup) -cne $priorHash -or @(Get-ChildItem -LiteralPath $profile -Force).Count) {
        throw 'Package marker or disposable profile changed during preflight.'
    }
    [IO.File]::WriteAllText($marker, $profile)
    $markerWritten = $true
    $result.phase = 'launch verified empty-profile Reader'
    if (Staged-Processes) { throw 'Picker QA started independently during preflight; no activation sent.' }
    $requested = [datetime]::UtcNow
    $result.activationRequestedAt = $requested.ToString('o')
    $activation = [Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw', '')
    $result.activationReturnedPid = $activation
    # Shell activation can return before the fresh process's image is queryable.
    # Never use a different PID or a process whose exact staged path is unproven.
    $process = Wait-For 'exact fresh staged Reader process' {
        $candidate = Get-Process -Id $activation -ErrorAction SilentlyContinue
        if ($candidate -and !$candidate.HasExited -and $candidate.Path -ieq $exe -and
            $candidate.StartTime.ToUniversalTime() -ge $requested.AddMilliseconds(-250)) { $candidate }
    }
    $result.readerPid = $process.Id
    $result.readerStartedAt = $process.StartTime.ToString('o')
    # Startup may overlap other builds. This is a functional wait, not a startup performance budget.
    $handle = [IntPtr](Wait-For 'staged Reader main window' {
        $process.Refresh()
        if ($process.HasExited) { throw 'The exact staged Reader exited before creating a window.' }
        if ($process.MainWindowHandle -ne 0) { $process.MainWindowHandle }
    } -TimeoutSeconds 60)
    $result.mainWindowObservedMsFromActivation = [math]::Round(([datetime]::UtcNow - $requested).TotalMilliseconds)
    if ([Makaw.QA.PickerProbe]::WindowPid($handle) -ne $process.Id) { throw 'Main HWND does not belong to the fresh Reader PID.' }
    $result.readerIntegrityRid = [MakawIntegrity]::Of($process.Handle)
    if ($RequireMediumIntegrity -and $result.readerIntegrityRid -ne 8192) {
        throw 'The Reader did not start at medium integrity; no controls invoked.'
    }
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($handle)
    $result.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($handle)
    Wait-For 'enabled Home Open File' { (Ready $root 'HomeOpenFile') -and (Control $root 'ReaderStatus' 'Ready to open a PDF') } | Out-Null
    if ($FocusProof) {
        $result.phase = 'establish foreground on exact Reader window'
        $result.readerInitiallyForeground = [Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $handle
        if (!$result.readerInitiallyForeground) {
            if ([Makaw.QA.PickerProbe]::WindowPid($handle) -ne $process.Id -or $process.HasExited) {
                throw 'The staged Reader window changed; no activation requested.'
            }
            # A single standard activation request; never inject a global keystroke or override Windows focus rules.
            $result.foregroundRequestAccepted = [Makaw.QA.PickerProbe]::SetForegroundWindow($handle)
            Wait-For 'the verified Reader to be foreground (no picker input sent)' {
                [Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $handle
            } | Out-Null
        }
    }
    $result.phase = 'Home picker selects first fixture'
    Picker 'HomeOpenFile' $first
    Wait-For 'page 1 of Harbour report' { (Is-Page 'Harbour report.pdf' 1) -and (Ready $root 'NextPage') } | Out-Null
    $result.homePickerFirstPage = $true
    Invoke-Button (Control $root 'NextPage')
    Wait-For 'page 2 and enabled bookmark' { (Is-Page 'Harbour report.pdf' 2) -and (Ready $root 'BookmarkPage') } | Out-Null
    Invoke-Button (Control $root 'BookmarkPage')
    Wait-For 'saved page 2 bookmark' { (Control $root 'BookmarkPage' 'Remove Bookmark') -and (Control $root 'ReaderStatus' 'Bookmarked page 2') } | Out-Null
    $result.phase = 'Documents picker cancels without replacing the page or bookmark'
    Picker 'DocumentsOpenFile'
    Wait-For 'unchanged page and bookmark after Cancel' {
        (Is-Page 'Harbour report.pdf' 2) -and (Control $root 'BookmarkPage' 'Remove Bookmark') -and (Control $root 'ReaderStatus' 'Bookmarked page 2')
    } | Out-Null
    $result.cancelPreservedPageAndBookmark = $true
    $result.phase = 'Documents picker reopens and selects a different fixture'
    Picker 'DocumentsOpenFile' $second
    Wait-For 'page 1 of Project notes' { (Is-Page 'Project notes.pdf' 1) -and (Control $root 'ReaderStatus' 'PDF opened') } | Out-Null
    $result.subsequentSelectionInSameWindow = $true
    $result.phase = 'ordinary close and state integrity'
    if (![Makaw.QA.NativeProbe]::Close($handle) -or !$process.WaitForExit(15000)) { throw 'Staged Reader did not exit on ordinary WM_CLOSE.' }
    $result.exitCode = $process.ExitCode
    if ($process.ExitCode -ne 0) { throw 'Staged Reader exited nonzero.' }
    $verifyDb = @"
import json, sqlite3, sys
from contextlib import closing
from pathlib import Path
profile, first, first_sha, second, second_sha = sys.argv[1:]
with closing(sqlite3.connect((Path(profile) / 'makaw.db').as_uri() + '?mode=ro', uri=True)) as db:
    integrity = db.execute('PRAGMA integrity_check').fetchall()
    rows = db.execute('SELECT d.path, lower(d.content_hash), d.page, d.page_count, b.page FROM reader_documents d LEFT JOIN reader_bookmarks b ON b.document_id=d.id').fetchall()
expected = {(first, first_sha, 2, 2, 2), (second, second_sha, 1, 2, None)}
if integrity != [('ok',)] or len(rows) != 2 or set(rows) != expected:
    raise SystemExit('SQLite or exact persisted page/bookmark check failed')
print(json.dumps({'integrity':'ok', 'documents':2, 'firstPage':2, 'firstBookmark':2, 'secondPage':1}))
"@
    $result.diskState = & py.exe -3 -I -B -c $verifyDb $profile $first $baseline[$first] $second $baseline[$second] | ConvertFrom-Json
    $result.sourceBytesUnchanged = (Sha $first) -ceq $baseline[$first] -and (Sha $second) -ceq $baseline[$second]
    if ($LASTEXITCODE -ne 0 -or $result.diskState.integrity -ne 'ok' -or !$result.sourceBytesUnchanged) { throw 'Durable state or source integrity did not match.' }
    $result.passed = $true
} catch {
    $result.failure = $_.Exception.Message
    throw
} finally {
    try {
        if ($process -and !$process.HasExited -and $handle -ne [IntPtr]::Zero -and [Makaw.QA.PickerProbe]::WindowPid($handle) -eq $process.Id) {
            # Close only the positively identified owned dialog and app. No global input/process kill.
            if ($dialog -ne [IntPtr]::Zero -and [Makaw.QA.PickerProbe]::OwnedForeground($handle) -eq $dialog) {
                $null = [Makaw.QA.NativeProbe]::Close($dialog)
            }
            if (![Makaw.QA.NativeProbe]::Close($handle) -or !$process.WaitForExit(15000)) { throw 'Reader QA is still running; retain marker backup and close that window normally.' }
            $result.cleanupExitCode = $process.ExitCode
        }
    } finally {
        try {
            if ($markerWritten) {
                if ((Staged-Processes) -or [IO.File]::ReadAllText($marker) -cne $profile) { throw 'QA marker or process changed; do not overwrite; retain the marker backup.' }
                [IO.File]::WriteAllBytes($marker, $priorBytes)
                $result.recoveryMarkerRestored = (Sha $marker) -ceq $priorHash
                if (!$result.recoveryMarkerRestored) { throw 'Previous marker did not restore byte-for-byte.' }
            }
            if ($original) {
                $result.originalReaderAfter = Original-State
                $result.originalReaderAndPdfDefaultUnchanged = ($result.originalReaderAfter | ConvertTo-Json -Compress) -ceq ($original | ConvertTo-Json -Compress)
                if (!$result.originalReaderAndPdfDefaultUnchanged) { throw 'Original Reader or PDF association state changed during test.' }
            }
            if ($result.passed) { $result.phase = 'complete' }
        } catch {
            $result.passed = $false
            $result.isolationFailure = $_.Exception.Message
            throw
        } finally {
            $result.finishedAt = (Get-Date).ToString('o')
            $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $log -Encoding utf8
        }
    }
}
"Reader QA picker proof: $log"
