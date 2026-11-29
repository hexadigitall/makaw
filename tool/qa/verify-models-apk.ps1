# Read-only. No ADB, signing, uploads, or installs. Used on Windows and Linux CI.
[CmdletBinding()]
param(
    [string]$ProfileDir = (Join-Path $PSScriptRoot '../../build/app/outputs/apk/profile'),
    [string]$Sdk = $(if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { $env:ANDROID_HOME })
)
$ErrorActionPreference = 'Stop'
$id = 'com.hexadigitall.makaw.qa.models'
$meta = Get-Content -LiteralPath (Join-Path $ProfileDir 'output-metadata.json') -Raw | ConvertFrom-Json
if ($meta.variantName -cne 'profile' -or $meta.applicationId -cne $id -or @($meta.elements).Count -ne 1) {
    throw 'Not the single side-by-side Models profile artifact; do not install.'
}
$leaf = $meta.elements[0].outputFile
if (!$leaf -or $leaf -notmatch '^[A-Za-z0-9_.+-]+\.apk$') { throw 'Unexpected APK filename.' }
$apk = Get-Item -LiteralPath (Join-Path $ProfileDir $leaf)
$tools = Get-ChildItem -Directory -LiteralPath (Join-Path $Sdk 'build-tools') |
    Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$tools) { throw 'No Android SDK build-tools found.' }
$win = $env:OS -eq 'Windows_NT'
$aapt = Join-Path $tools.FullName $(if ($win) { 'aapt.exe' } else { 'aapt' })
$signer = Join-Path $tools.FullName $(if ($win) { 'apksigner.bat' } else { 'apksigner' })
$badging = & $aapt dump badging $apk.FullName
if ($LASTEXITCODE -ne 0 -or !($badging -cmatch "^package: name='com\.hexadigitall\.makaw\.qa\.models' ") -or
    !($badging -cmatch "^application-label:'Makaw Models QA'$")) { throw 'Packaged ID or label mismatch.' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($apk.FullName)
try {
    $aot = $archive.GetEntry('lib/arm64-v8a/libapp.so')
    if (!$aot -or $aot.Length -le 0) { throw 'Missing ARM64 Flutter application image.' }
} finally { $archive.Dispose() }
$signature = & $signer verify $apk.FullName
if ($LASTEXITCODE -ne 0) { throw "APK signature verification failed: $signature" }
[pscustomobject]@{ package = $id; label = 'Makaw Models QA'; version = $meta.elements[0].versionName;
    bytes = $apk.Length; sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $apk.FullName).Hash.ToLowerInvariant();
    apk = $apk.FullName } | ConvertTo-Json
