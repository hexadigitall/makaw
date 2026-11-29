# Read-only check. Does not connect to a phone, sign, install or launch anything.
param([string]$Sdk = 'D:\android-sdk')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
$dir = Join-Path $root 'build/app/outputs/apk/profile'
$meta = Get-Content -LiteralPath (Join-Path $dir 'output-metadata.json') -Raw | ConvertFrom-Json
$id = 'com.hexadigitall.makaw.qa.tb1'
if ($meta.variantName -ne 'profile' -or $meta.applicationId -ne $id -or $meta.elements.Count -ne 1) {
    throw 'Not the single side-by-side TB1 profile output.'
}
$leaf = $meta.elements[0].outputFile
if (!$leaf -or [IO.Path]::GetFileName($leaf) -ne $leaf) { throw 'Invalid APK filename.' }
$apk = Get-Item -LiteralPath (Join-Path $dir $leaf)
$tools = Join-Path $Sdk 'build-tools/36.0.0'
$badging = & (Join-Path $tools 'aapt.exe') dump badging $apk.FullName
if ($LASTEXITCODE -ne 0 -or !($badging -match "^package: name='com\.hexadigitall\.makaw\.qa\.tb1' ") -or
    !($badging -match "^application-label:'Makaw Tab QA'") -or !($badging -match "^native-code:.*'arm64-v8a'")) {
    throw 'Packaged identity, label or ABI mismatch; do not install.'
}
# A side-by-side profile built without the Dart define is still the right
# package ID, but cannot produce these samples. Check the packaged AOT image.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($apk.FullName)
try {
    $entry = $archive.GetEntry('lib/arm64-v8a/libapp.so')
    if (!$entry) { throw 'Missing ARM64 AOT application.' }
    $marker = 'Makaw.TB1.'; $seen = $false; $carry = ''
    $buffer = [char[]]::new(65536)
    $reader = [IO.StreamReader]::new($entry.Open(), [Text.Encoding]::GetEncoding(28591), $false, 65536)
    try {
        while (($n = $reader.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $window = $carry + [string]::new($buffer, 0, $n)
            if ($window.Contains($marker)) { $seen = $true; break }
            $carry = $window.Substring([Math]::Max(0, $window.Length - $marker.Length + 1))
        }
    } finally { $reader.Dispose() }
    if (!$seen) { throw 'Missing TB1 marker in packaged AOT image; check the profile Dart define.' }
} finally { $archive.Dispose() }
& (Join-Path $tools 'apksigner.bat') verify $apk.FullName
if ($LASTEXITCODE -ne 0) { throw 'APK signature did not verify.' }
[pscustomobject]@{ package = $id; version = $meta.elements[0].versionName; label = 'Makaw Tab QA';
    bytes = $apk.Length; sha256 = (Get-FileHash -LiteralPath $apk.FullName -Algorithm SHA256).Hash;
    apk = $apk.FullName } | ConvertTo-Json
