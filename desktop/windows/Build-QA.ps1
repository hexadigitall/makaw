[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$OutputDirectory,
    [string]$DotNet = 'D:\develop\dotnet-10.0.405\dotnet.exe',
    [string]$CacheRoot = 'D:\develop',
    [string]$TempDirectory = 'D:\Makaw-QA\temp',
    [string]$WindowsSdkBin = "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.0.26100.0\x64",
    [switch]$ConPtyProof,
    [switch]$WebView2Proof,
    [switch]$ReaderRecoveryProof,
    [switch]$ReaderPickerProof,
    [switch]$ReaderPickerFocusProof,
    [switch]$FilesPreview,
    [switch]$DocxPreview,
    [switch]$BrowserPreview,
    [switch]$BrowserSessionPreview,
    [switch]$BrowserDownloadsPreview,
    [switch]$MusicPreview,
    [switch]$StudioPreview,
    [switch]$StudioTerminalPreview
)

$ErrorActionPreference = 'Stop'
if (@($ConPtyProof, $WebView2Proof, $ReaderRecoveryProof, $ReaderPickerProof, $ReaderPickerFocusProof, $FilesPreview, $DocxPreview, $BrowserPreview, $BrowserSessionPreview, $BrowserDownloadsPreview, $MusicPreview, $StudioPreview, $StudioTerminalPreview).Where({ $_ }).Count -gt 1) {
    throw 'Choose one QA proof flavor.'
}
$output = [IO.Path]::GetFullPath($OutputDirectory)
$parent = Split-Path -Parent $output
$makeAppx = Join-Path $WindowsSdkBin 'makeappx.exe'
foreach ($directory in @($parent, $CacheRoot, $TempDirectory)) {
    if (!(Test-Path -LiteralPath $directory -PathType Container)) { throw "Missing directory: $directory" }
    if ([IO.Path]::GetPathRoot($directory) -ine 'D:\') { throw "Use D: for QA outputs and caches: $directory" }
}
foreach ($exe in @($DotNet, $makeAppx)) {
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Missing build tool: $exe" }
}
if (Test-Path -LiteralPath $output) { throw "Choose a fresh output directory: $output" }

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
$app = Join-Path $output 'app'
Push-Location -LiteralPath $PSScriptRoot
try {
    $sdk = & $DotNet --version
    if ($LASTEXITCODE -ne 0) { throw 'Pinned .NET SDK is not available' }
    & $DotNet restore $project --locked-mode
    if ($LASTEXITCODE -ne 0) { throw 'Locked restore failed' }
    & $DotNet publish $project -c Release --no-restore -o $app -p:UseSharedCompilation=false
    if ($LASTEXITCODE -ne 0) { throw 'Release publish failed' }
    # CLI publish omits the WinUI markup compiler's application payload.
    $build = & $DotNet msbuild $project -p:Configuration=Release -getProperty:TargetDir
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $build -PathType Container)) { throw 'Build output not found' }
    foreach ($resource in @('App.xbf', 'MainWindow.xbf', 'Makaw.Desktop.pri')) {
        Copy-Item -LiteralPath (Join-Path $build $resource) -Destination (Join-Path $app $resource)
    }
} finally {
    Pop-Location
}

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
$manifestFile, $flavor = if ($ConPtyProof) { 'AppxManifest.ConPty.xml', 'conpty-qa' }
    elseif ($WebView2Proof) { 'AppxManifest.WebView2.xml', 'webview2-qa' }
    elseif ($ReaderRecoveryProof) { 'AppxManifest.ReaderRecovery.xml', 'reader-recovery-qa' }
    elseif ($ReaderPickerProof) { 'AppxManifest.ReaderPicker.xml', 'reader-picker-qa' }
    elseif ($ReaderPickerFocusProof) { 'AppxManifest.ReaderPickerFocus.xml', 'reader-picker-focus-qa' }
    elseif ($FilesPreview) { 'AppxManifest.Files.xml', 'files-qa' }
    elseif ($DocxPreview) { 'AppxManifest.Docx.xml', 'docx-qa' }
    elseif ($BrowserPreview) { 'AppxManifest.Browser.xml', 'browser-qa' }
    elseif ($BrowserSessionPreview) { 'AppxManifest.BrowserSession.xml', 'browser-session-qa' }
    elseif ($BrowserDownloadsPreview) { 'AppxManifest.BrowserDownloads.xml', 'browser-downloads-qa' }
    elseif ($MusicPreview) { 'AppxManifest.Music.xml', 'music-qa' }
    elseif ($StudioPreview) { 'AppxManifest.Studio.xml', 'studio-qa' }
    elseif ($StudioTerminalPreview) { 'AppxManifest.StudioTerminal.xml', 'studio-terminal-qa' }
    else { 'AppxManifest.xml', 'qa' }
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "packaging\$manifestFile") -Destination $manifest
[xml]$manifestDetails = Get-Content -LiteralPath $manifest -Raw
$version = $manifestDetails.Package.Identity.Version
$package = Join-Path $output "makaw-desktop-$flavor-$version-x64.msix"
$packLog = Join-Path $output 'makeappx.log'
& $makeAppx pack /d $app /p $package /o *> $packLog
if ($LASTEXITCODE -ne 0) { throw "MakeAppx validation/pack failed; see $packLog" }

$sourceCommit = & git.exe -C $repo rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Could not record source revision' }
$inputs = [ordered]@{}
foreach ($file in (Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Sort-Object FullName)) {
    $relative = $file.FullName.Substring($PSScriptRoot.Length + 1)
    if ($relative -notmatch '(^|[\\/])(bin|obj|AppPackages|__pycache__)([\\/]|$)') {
        $inputs[$relative] = Get-Sha256 $file.FullName
    }
}
foreach ($asset in @('assets/makaw_logo_256.png', 'assets/makaw_favicon.ico')) {
    $inputs[$asset] = Get-Sha256 (Join-Path $repo $asset)
}
[pscustomobject]@{
    kind = 'Windows-native QA build'; signed = $false; sdk = $sdk; sourceCommit = $sourceCommit
    sourceFileSha256 = $inputs; appDirectory = $app; package = $package
    exeSha256 = Get-Sha256 (Join-Path $app 'Makaw.Desktop.exe')
    applicationSha256 = Get-Sha256 (Join-Path $app 'Makaw.Desktop.dll')
    msixSha256 = Get-Sha256 $package
    createdAt = (Get-Date).ToUniversalTime().ToString('o')
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $output 'build-evidence.json') -Encoding UTF8
"QA package: $package"
