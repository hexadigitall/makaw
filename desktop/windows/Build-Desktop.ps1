[CmdletBinding()]
param(
    [string]$OutputDirectory = 'D:\Makaw-Releases\Windows\Makaw-3.10.0',
    [string]$DotNet = 'D:\develop\dotnet-10.0.405\dotnet.exe',
    [string]$CacheRoot = 'D:\develop',
    [string]$TempDirectory = 'D:\Makaw-QA\tmp',
    [string]$WindowsSdkBin = "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.0.26100.0\x64",
    [switch]$Register,
    [switch]$SkipArchives,
    [switch]$SkipRestore
)

$ErrorActionPreference = 'Stop'
$output = [IO.Path]::GetFullPath($OutputDirectory)
$parent = Split-Path -Parent $output
$makeAppx = Join-Path $WindowsSdkBin 'makeappx.exe'
foreach ($directory in @($CacheRoot, $TempDirectory)) {
    if (!(Test-Path -LiteralPath $directory -PathType Container)) { throw "Missing directory: $directory" }
    if ([IO.Path]::GetPathRoot($directory) -ine 'D:\') { throw "Use D: for caches and temp files: $directory" }
}
if ([IO.Path]::GetPathRoot($output) -ine 'D:\') { throw "Use D: for build output: $output" }
foreach ($exe in @($DotNet, $makeAppx)) {
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Missing build tool: $exe" }
}
if (Test-Path -LiteralPath $output) { throw "Choose a fresh output directory: $output" }
[IO.Directory]::CreateDirectory($parent) | Out-Null

$env:TEMP = $TempDirectory
$env:TMP = $TempDirectory
$env:DOTNET_ROOT = Split-Path -Parent $DotNet
$env:DOTNET_CLI_HOME = Join-Path $CacheRoot 'dotnet-home'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
$env:DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE = 'true'
$env:NUGET_PACKAGES = Join-Path $CacheRoot 'nuget\packages'
$env:NUGET_HTTP_CACHE_PATH = Join-Path $CacheRoot 'nuget\http-cache'
$env:NUGET_PLUGINS_CACHE_PATH = Join-Path $CacheRoot 'nuget\plugin-cache'
$env:NUGET_SCRATCH = Join-Path $TempDirectory 'NuGetScratch'

function Get-Sha256([string]$Path) {
    $source = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($source))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $source.Dispose() }
}

function New-Tile([System.Drawing.Image]$Source, [int]$Edge, [string]$Path) {
    $tile = [System.Drawing.Bitmap]::new($Edge, $Edge)
    $graphics = [System.Drawing.Graphics]::FromImage($tile)
    try {
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $scale = [Math]::Min($Edge / $Source.Width, $Edge / $Source.Height)
        $width = [int]($Source.Width * $scale)
        $height = [int]($Source.Height * $scale)
        $graphics.DrawImage($Source, [int](($Edge - $width) / 2), [int](($Edge - $height) / 2), $width, $height)
        $tile.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $tile.Dispose()
    }
}

$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$project = Join-Path $PSScriptRoot 'Makaw.Desktop\Makaw.Desktop.csproj'
$portable = Join-Path $output 'portable'
$app = Join-Path $output 'app'

Push-Location -LiteralPath $PSScriptRoot
try {
    $sdk = & $DotNet --version
    if ($LASTEXITCODE -ne 0) { throw 'Pinned .NET SDK is not available' }
    if (-not $SkipRestore) {
        & $DotNet restore $project --locked-mode
        if ($LASTEXITCODE -ne 0) { throw 'Locked restore failed' }
    }
    & $DotNet publish $project -c Release --no-restore -o $portable -p:UseSharedCompilation=false
    if ($LASTEXITCODE -ne 0) { throw 'Release publish failed' }
    $build = & $DotNet msbuild $project -p:Configuration=Release -getProperty:TargetDir
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $build -PathType Container)) { throw 'Build output not found' }
    Get-ChildItem -LiteralPath $build -Filter '*.xbf' -Recurse -File | ForEach-Object {
        $relative = $_.FullName.Substring($build.TrimEnd('\').Length + 1)
        $dest = Join-Path $portable $relative
        [IO.Directory]::CreateDirectory((Split-Path -Parent $dest)) | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
    }
    Copy-Item -LiteralPath (Join-Path $build 'Makaw.Desktop.pri') -Destination (Join-Path $portable 'Makaw.Desktop.pri') -Force
} finally {
    Pop-Location
}

[IO.Directory]::CreateDirectory($app) | Out-Null
& robocopy.exe $portable $app /E /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Failed to stage app directory from $portable (robocopy exit $LASTEXITCODE)" }

$tileDirectory = Join-Path $app 'Assets'
[IO.Directory]::CreateDirectory($tileDirectory) | Out-Null
Add-Type -AssemblyName System.Drawing
$brandPath = Join-Path $repo 'assets\makaw_logo_256.png'
$brand = [System.Drawing.Image]::FromFile($brandPath)
try {
    New-Tile $brand 50 (Join-Path $tileDirectory 'StoreLogo.png')
    New-Tile $brand 44 (Join-Path $tileDirectory 'Square44x44Logo.png')
    New-Tile $brand 150 (Join-Path $tileDirectory 'Square150x150Logo.png')
} finally {
    $brand.Dispose()
}

$manifest = Join-Path $app 'AppxManifest.xml'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'packaging\AppxManifest.Makaw.xml') -Destination $manifest
[xml]$manifestDetails = Get-Content -LiteralPath $manifest -Raw
$version = $manifestDetails.Package.Identity.Version
$shortVersion = ($version -split '\.')[0..2] -join '.'

$portableZip = $null
$msix = $null
$portableZipSha256 = $null
$msixSha256 = $null
if (-not $SkipArchives) {
    $portableZip = Join-Path $output "Makaw-$shortVersion-win-x64-portable.zip"
    Compress-Archive -Path (Join-Path $portable '*') -DestinationPath $portableZip -CompressionLevel Optimal
    $portableZipSha256 = Get-Sha256 $portableZip

    $msix = Join-Path $output "Makaw-$shortVersion-x64.msix"
    $packLog = Join-Path $output 'makeappx.log'
    & $makeAppx pack /d $app /p $msix /o *> $packLog
    if ($LASTEXITCODE -ne 0) { throw "MakeAppx validation/pack failed; see $packLog" }
    $msixSha256 = Get-Sha256 $msix
}

$sourceCommit = & git.exe -C $repo rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Could not record source revision' }

if ($Register) {
    $existing = Get-AppxPackage -Name 'Hexadigitall.Makaw.Desktop' -ErrorAction SilentlyContinue
    if ($existing) {
        $running = Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object {
            $_.Path -and $_.Path.StartsWith($existing.InstallLocation, [StringComparison]::OrdinalIgnoreCase)
        }
        if ($running) { throw 'Close the currently running Makaw desktop app before re-registering.' }
    }
    $beforePdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
    $beforeDocx = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.docx\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
    Add-AppxPackage -Register $manifest
    $pkg = Get-AppxPackage -Name 'Hexadigitall.Makaw.Desktop'
    if (!$pkg -or $pkg.Status -ne 'Ok' -or $pkg.InstallLocation -ine $app) {
        throw 'Makaw desktop registration failed verification.'
    }
    $afterPdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
    $afterDocx = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.docx\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
    if ($beforePdf -cne $afterPdf -or $beforeDocx -cne $afterDocx) {
        throw 'Existing default document handler changed unexpectedly.'
    }
}

$info = [pscustomobject]@{
    kind = 'Makaw Windows native unified build'
    version = $version
    signed = $false
    sdk = $sdk
    sourceCommit = $sourceCommit
    portableDirectory = $portable
    portableZip = $portableZip
    appDirectory = $app
    msix = $msix
    registered = [bool]$Register
    exeSha256 = Get-Sha256 (Join-Path $portable 'Makaw.Desktop.exe')
    applicationSha256 = Get-Sha256 (Join-Path $portable 'Makaw.Desktop.dll')
    portableZipSha256 = $portableZipSha256
    msixSha256 = $msixSha256
    createdAt = (Get-Date).ToUniversalTime().ToString('o')
}
$info | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $output 'build-info.json') -Encoding UTF8
$info | Select-Object version, portableZip, msix, registered, exeSha256, applicationSha256 | Format-List
