#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$RunDirectory, [string]$DotNetRoot = 'D:\develop\dotnet-10.0.405')
$ErrorActionPreference = 'Stop'
$run = [IO.Path]::GetFullPath($RunDirectory)
if ($run -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $run)) { throw 'Choose a fresh D: QA output directory.' }
$env:TEMP = 'D:\Makaw-QA\tmp'; $env:TMP = $env:TEMP
$env:DOTNET_ROOT = $DotNetRoot
$env:DOTNET_CLI_HOME = 'D:\develop\dotnet-home'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
$env:DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE = 'true'
$env:NUGET_PACKAGES = 'D:\develop\nuget\packages'
$env:NUGET_HTTP_CACHE_PATH = 'D:\develop\nuget\http-cache'
$env:NUGET_PLUGINS_CACHE_PATH = 'D:\develop\nuget\plugin-cache'
$env:NUGET_SCRATCH = 'D:\Makaw-QA\tmp\NuGetScratch'
$dotnet = Join-Path $DotNetRoot 'dotnet.exe'
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$artifacts = Join-Path $run 'artifacts'
$project = Join-Path $PSScriptRoot 'DelimitedSheetReader.Tests.csproj'
[IO.Directory]::CreateDirectory($run) | Out-Null
$result = [ordered]@{ startedAt = (Get-Date).ToString('o'); sourceCommit = (git -C $repo rev-parse HEAD); inputs = [ordered]@{}; scope = 'Host-only CSV/TSV intake (no Windows UI or XLSX).'; passed = $false }
if ($LASTEXITCODE) { throw 'Could not identify the source base.' }
function Sha([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() }
$base = 'desktop/windows/Makaw.Desktop/'
foreach ($file in @('Domain/SheetAddress.cs','Domain/DelimitedSheet.cs','Domain/DocumentState.cs','Domain/FileExclusionFilter.cs','Platform/DelimitedSheetReader.cs' | ForEach-Object { $base + $_ }) +
    @('desktop/windows/global.json','tool/qa/windows_sheets/DelimitedSheetReader.Tests.csproj','tool/qa/windows_sheets/Program.cs','tool/qa/windows_sheets/Test-HostDelimitedSheets.ps1')) {
    $result.inputs[$file] = Sha (Join-Path $repo $file)
}
Push-Location -LiteralPath (Join-Path $repo 'desktop/windows')
try {
    $result.sdk = & $dotnet --version
    if ($LASTEXITCODE) { throw 'Pinned SDK lookup failed.' }
    & $dotnet build $project --configuration Release --artifacts-path $artifacts --nologo --disable-build-servers -p:UseSharedCompilation=false -p:NuGetAudit=false *> (Join-Path $run 'build.log')
    if ($LASTEXITCODE) { throw 'Delimited worksheet host build failed; see build.log.' }
    $dll = Join-Path $artifacts 'bin/DelimitedSheetReader.Tests/release/DelimitedSheetReader.Tests.dll'
    $result.dllSha256 = Sha $dll
    $result.inputsUnchanged = @($result.inputs.Keys | Where-Object { (Sha (Join-Path $repo $_)) -cne $result.inputs[$_] }).Count -eq 0
    if (!$result.inputsUnchanged) { throw 'Host inputs changed during build.' }
    $log = Join-Path $run 'results.txt'
    & $dotnet $dll *> $log
    $result.exitCode = $LASTEXITCODE
    $result.summary = Get-Content -LiteralPath $log -Tail 1
    $result.summary
    if ($result.exitCode) { throw 'Delimited worksheet host cases failed; see results.txt.' }
    $result.passed = $true
} catch {
    $result.failure = $_.Exception.Message
    throw
} finally {
    Pop-Location
    $result.finishedAt = (Get-Date).ToString('o')
    $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $run 'evidence.json') -Encoding utf8
}
