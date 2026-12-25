#Requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ArtifactDirectory,
    [Parameter(Mandatory)] [string]$OperatorProfile
)
$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'
$env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$profile = [IO.Path]::GetFullPath($OperatorProfile)
if ($stage -notlike 'D:\Makaw-QA\*' -or $profile -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $profile) -or
    $profile.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Use a verified D: stage and a fresh, separate operator profile.' }
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$windows = Join-Path $repo 'desktop\windows'
$app = Join-Path $stage 'app'
$manifest = Join-Path $app 'AppxManifest.xml'
$marker = Join-Path $app 'qa-profile.txt'
$identity = 'Hexadigitall.Makaw.DesktopFilesQA'
function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
$build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
[xml]$xml = Get-Content -LiteralPath $manifest -Raw
if ($xml.Package.Identity.Name -cne $identity -or $xml.SelectNodes("//*[local-name()='Extensions']").Count -ne 0 -or
    $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
    (Sha $build.package) -cne $build.msixSha256 -or (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or
    (Sha (Join-Path $app 'Makaw.Desktop.exe')) -cne $build.exeSha256 -or
    (Sha $manifest) -cne $build.sourceFileSha256.'packaging\AppxManifest.Files.xml') { throw 'Files QA identity or payload mismatch.' }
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
if ((Get-AppxPackage -Name $identity) -or (Test-Path -LiteralPath $marker)) { throw 'Close and separately review the existing Files QA registration or stage; this script does not replace it.' }
foreach ($scope in 'Process','User','Machine') {
    if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'QA profile override is set.' }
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
    originalRegistrationsAndPdfHandlerUnchanged = $unchanged; baseline = $before; postflight = $after
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Encoding utf8
if (!$package -or $package.InstallLocation -ine $app -or !$package.IsDevelopmentMode -or $package.Status -ne 'Ok' -or !$unchanged) { throw 'Registration or isolation check failed; see registration-evidence.json.' }
[pscustomobject]$result | Select-Object packageFullName, location, development, status, msixSha256, applicationSha256, verifiedInputCount, originalRegistrationsAndPdfHandlerUnchanged | Format-List
