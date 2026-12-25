#Requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ArtifactDirectory,
    [Parameter(Mandatory)] [string]$OperatorProfile,
    [Parameter(Mandatory)] [ValidateSet('Browser','BrowserSession','BrowserDownloads','Music','Studio','StudioTerminal','Docx')] [string]$Preview,
    [string]$PreviousDownloadsStage
)
$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'
$env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$profile = [IO.Path]::GetFullPath($OperatorProfile)
if ($stage -notlike 'D:\Makaw-QA\*' -or $profile -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $profile) -or
    $profile.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Use a verified D: stage and a fresh, separate operator profile.' }
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$windows = Join-Path $repo 'desktop\windows'
$app = Join-Path $stage 'app'
$manifest = Join-Path $app 'AppxManifest.xml'
$marker = Join-Path $app 'qa-profile.txt'
$identity = 'Hexadigitall.Makaw.Desktop'+$Preview+'QA'
$manifestInput = 'packaging\AppxManifest.'+$Preview+'.xml'
function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
$build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
[xml]$xml = Get-Content -LiteralPath $manifest -Raw
if ($xml.Package.Identity.Name -cne $identity -or $xml.SelectNodes("//*[local-name()='Extensions']").Count -ne 0 -or
    $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
    (Sha $build.package) -cne $build.msixSha256 -or (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or
    (Sha (Join-Path $app 'Makaw.Desktop.exe')) -cne $build.exeSha256 -or
    (Sha $manifest) -cne $build.sourceFileSha256.$manifestInput) { throw "$Preview QA identity or payload mismatch." }
$count = 0
foreach ($item in $build.sourceFileSha256.PSObject.Properties) {
    $source = if ($item.Name -like 'assets/*') { Join-Path $repo $item.Name } else { Join-Path $windows $item.Name }
    if ((Sha $source) -cne $item.Value) { throw "Input changed since build: $($item.Name)." }
    $count++
}
$compared = @('AppxManifest.xml','Makaw.Desktop.exe','Makaw.Desktop.dll','MainWindow.xbf','Makaw.Desktop.pri')
$zip = [IO.Compression.ZipFile]::OpenRead($build.package)
try {
    foreach ($file in $compared) {
        $entry = $zip.GetEntry($file)
        if (!$entry) { throw "Missing packed file: $file." }
        $stream = $entry.Open()
        try { $packed = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)).ToLowerInvariant() }
        finally { $stream.Dispose() }
        if ($packed -cne (Sha (Join-Path $app $file))) { throw "Packed file mismatch: $file." }
    }
} finally { $zip.Dispose() }
if (Test-Path -LiteralPath $marker) { throw 'The destination stage already has a profile marker.' }
$prior = @(Get-AppxPackage -Name $identity)
$previousReceipt = $null
if ($PreviousDownloadsStage) {
    if ($Preview -cne 'BrowserDownloads' -or $prior.Count -ne 1) { throw 'This opt-in successor flow requires one exact Downloads development registration.' }
    $oldStage = (Resolve-Path -LiteralPath $PreviousDownloadsStage).Path
    $oldApp = Join-Path $oldStage 'app'
    $oldMarker = Join-Path $oldApp 'qa-profile.txt'
    $oldExe = Join-Path $oldApp 'Makaw.Desktop.exe'
    if ($oldStage -notlike 'D:\Makaw-QA\*' -or $oldStage -ieq $stage -or $prior[0].InstallLocation -ine $oldApp -or
        !$prior[0].IsDevelopmentMode -or $prior[0].Status -ne 'Ok' -or [version]$xml.Package.Identity.Version -le $prior[0].Version -or
        (Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -ieq $oldExe)) {
        throw 'The existing preview is not the exact idle, older D: Downloads development stage.'
    }
    $oldBuild = Get-Content -LiteralPath (Join-Path $oldStage 'build-evidence.json') -Raw | ConvertFrom-Json
    $oldReg = Get-Content -LiteralPath (Join-Path $oldStage 'registration-evidence.json') -Raw | ConvertFrom-Json
    [xml]$oldManifest = Get-Content -LiteralPath (Join-Path $oldApp 'AppxManifest.xml') -Raw
    if ($oldReg.packageFullName -cne $prior[0].PackageFullName -or $oldReg.location -ine $oldApp -or $oldBuild.appDirectory -ine $oldApp -or
        $oldManifest.Package.Identity.Name -cne $identity -or $oldManifest.SelectNodes("//*[local-name()='Extensions']").Count -ne 0 -or
        (Split-Path -Parent $oldBuild.package) -ine $oldStage -or $oldReg.msixSha256 -cne $oldBuild.msixSha256 -or
        (Sha $oldBuild.package) -cne $oldBuild.msixSha256 -or (Sha $oldExe) -cne $oldBuild.exeSha256 -or
        (Sha (Join-Path $oldApp 'Makaw.Desktop.dll')) -cne $oldBuild.applicationSha256 -or
        (Sha (Join-Path $oldApp 'AppxManifest.xml')) -cne $oldBuild.sourceFileSha256.$manifestInput -or
        [IO.File]::ReadAllText($oldMarker) -cne $oldReg.profile) { throw 'Previous Downloads preview failed its exact-payload/profile gate.' }
    $previousReceipt = [ordered]@{ packageFullName = $oldReg.packageFullName; stage = $oldStage; msixSha256 = $oldBuild.msixSha256; profile = $oldReg.profile }
} elseif ($prior.Count) { throw "Close and separately review the existing $Preview QA registration. No other preview is replaced." }
foreach ($scope in 'Process','User','Machine') {
    if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'QA profile override is set.' }
}
function Get-OpenWith([string]$Extension) {
    $classes = Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$Extension" -ErrorAction SilentlyContinue
    $key = Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$Extension\OpenWithProgids" -ErrorAction SilentlyContinue
    $userKey = Get-Item -LiteralPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Extension\OpenWithProgids" -ErrorAction SilentlyContinue
    [ordered]@{
        classDefault = if ($classes) { $classes.GetValue('') }
        userChoice = Get-ItemPropertyValue -LiteralPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Extension\UserChoice" -Name ProgId -ErrorAction SilentlyContinue
        classOpenWith = @(if ($key) { $key.GetValueNames() | Sort-Object })
        userOpenWith = @(if ($userKey) { $userKey.GetValueNames() | Sort-Object })
    }
}
function Get-ReaderState {
    $key = Get-Item -LiteralPath 'Registry::HKEY_CLASSES_ROOT\.pdf\OpenWithProgids' -ErrorAction SilentlyContinue
    [ordered]@{
        packages = @(Get-AppxPackage -Name 'Hexadigitall.Makaw.*' | Where-Object Name -CNE $identity | Sort-Object Name | ForEach-Object {
            $otherMarker = Join-Path $_.InstallLocation 'qa-profile.txt'
            [ordered]@{ name = $_.PackageFullName; location = $_.InstallLocation; manifest = Sha (Join-Path $_.InstallLocation 'AppxManifest.xml'); marker = if (Test-Path -LiteralPath $otherMarker) { Sha $otherMarker } }
        })
        defaultPdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
        openWith = @(if ($key) { $key.GetValueNames() | Sort-Object })
        docxHandlers = Get-OpenWith '.docx'
    }
}
$before = Get-ReaderState
[IO.Directory]::CreateDirectory($profile) | Out-Null
[IO.File]::WriteAllText($marker, $profile)
Add-AppxPackage -Register $manifest
$package = Get-AppxPackage -Name $identity
$after = Get-ReaderState
$unchanged = ($before | ConvertTo-Json -Depth 6 -Compress) -ceq ($after | ConvertTo-Json -Depth 6 -Compress)
$result = [ordered]@{
    verifiedAt = (Get-Date).ToString('o'); packageFullName = $package.PackageFullName; packageFamilyName = $package.PackageFamilyName
    location = $package.InstallLocation; development = [bool]$package.IsDevelopmentMode; status = [string]$package.Status
    msixSha256 = $build.msixSha256; applicationSha256 = $build.applicationSha256; sourceCommit = $build.sourceCommit
    verifiedInputCount = $count; matchedPackagedFiles = $compared; profile = $profile
    originalRegistrationsAndPdfHandlerUnchanged = $unchanged; originalRegistrationsAndDocumentHandlersUnchanged = $unchanged
    baseline = $before; postflight = $after; supersedes = $previousReceipt
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Encoding utf8
if (!$package -or $package.InstallLocation -ine $app -or !$package.IsDevelopmentMode -or $package.Status -ne 'Ok' -or !$unchanged) { throw 'Registration or isolation check failed; see registration-evidence.json.' }
[pscustomobject]$result | Select-Object packageFullName, location, development, status, msixSha256, applicationSha256, verifiedInputCount, originalRegistrationsAndPdfHandlerUnchanged | Format-List
