#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$RunDirectory, [string]$DotNetRoot = 'D:\develop\dotnet-10.0.405')
$ErrorActionPreference = 'Stop'
$run = [IO.Path]::GetFullPath($RunDirectory)
if ($run -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $run)) { throw 'Choose a new D: QA output directory.' }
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
[IO.Directory]::CreateDirectory($run) | Out-Null
$result = [ordered]@{ sourceCommit = (git -C $repo rev-parse HEAD); startedAt = (Get-Date).ToString('o'); inputs = [ordered]@{}; suites = @(); passed = $false }
$windows = 'desktop/windows/Makaw.Desktop/'
foreach ($file in @('Domain/DocxDocument.cs', 'Domain/DocumentState.cs', 'Domain/FileExclusionFilter.cs', 'Platform/OfficePackageProbe.cs', 'Platform/DocxBodyReader.cs' | ForEach-Object { $windows + $_ }) +
    @('tool/qa/windows_docx/Program.cs','tool/qa/windows_docx/DocxBodyReader.Tests.csproj','tool/qa/windows_docx/Test-HostDocx.ps1',
      'tool/qa/windows_office/Program.cs','tool/qa/windows_office/OfficePackageProbe.Tests.csproj')) {
    $result.inputs[$file] = (Get-FileHash -LiteralPath (Join-Path $repo $file)).Hash.ToLowerInvariant()
}
Push-Location -LiteralPath (Join-Path $repo 'desktop/windows')
try {
    $result.sdk = & $dotnet --version
    if ($LASTEXITCODE) { throw 'Pinned SDK lookup failed.' }
    foreach ($relative in @('tool/qa/windows_docx/DocxBodyReader.Tests.csproj','tool/qa/windows_office/OfficePackageProbe.Tests.csproj')) {
        $name = [IO.Path]::GetFileNameWithoutExtension($relative)
        $project = Join-Path $repo $relative
        & $dotnet build $project --configuration Release --artifacts-path $artifacts --nologo -p:UseSharedCompilation=false *> (Join-Path $run ($name+'.build.log'))
        if ($LASTEXITCODE) { throw "Host build failed for $name." }
        $dll = Join-Path $artifacts "bin/$name/release/$name.dll"
        $log = Join-Path $run ($name+'.results.txt')
        & $dotnet $dll *> $log
        $code = $LASTEXITCODE
        $lines = @(Get-Content -LiteralPath $log)
        $result.suites += [ordered]@{ name = $name; exit = $code; summary = $lines[-1]; dllSha256 = (Get-FileHash -LiteralPath $dll).Hash.ToLowerInvariant() }
        $lines[-1]
        if ($code) { throw "Host cases failed for $name." }
    }
    $result.passed = $true
} finally {
    Pop-Location
    $result.finishedAt = (Get-Date).ToString('o')
    $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $run 'evidence.json') -Encoding utf8
}
