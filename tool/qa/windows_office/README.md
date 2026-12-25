# Windows native Office package intake — host check

This WD2 companion links the actual C# Windows adapter and privacy filter. It creates only synthetic ZIP/package metadata streams in memory, with intentionally inert main parts. It checks routing and failure semantics, **not** layout, Office compatibility, a built/installed WinUI feature, or release readiness. There are no new file associations, engine dependencies, external processes for rendering, account calls or device changes.

From the repository root in PowerShell, use the pinned SDK, D: caches and a new output directory:

```powershell
$env:TEMP = 'D:\Makaw-QA\tmp'
$env:TMP = $env:TEMP
$env:DOTNET_ROOT = 'D:\develop\dotnet-10.0.405'
$env:DOTNET_CLI_HOME = 'D:\develop\dotnet-home'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
$env:DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE = 'true'
$env:NUGET_PACKAGES = 'D:\develop\nuget\packages'
$env:NUGET_HTTP_CACHE_PATH = 'D:\develop\nuget\http-cache'
$env:NUGET_PLUGINS_CACHE_PATH = 'D:\develop\nuget\plugin-cache'
$env:NUGET_SCRATCH = 'D:\Makaw-QA\tmp\NuGetScratch'
$dotnet = Join-Path $env:DOTNET_ROOT 'dotnet.exe'
$run = 'D:\Makaw-QA\WD2-office-intake-host-next'
New-Item -ItemType Directory -Path $run -ErrorAction Stop | Out-Null
& $dotnet build .\tool\qa\windows_office\OfficePackageProbe.Tests.csproj `
    --configuration Release --artifacts-path "$run\artifacts" --nologo
if ($LASTEXITCODE) { throw "Office intake host build failed ($LASTEXITCODE)." }
& $dotnet "$run\artifacts\bin\OfficePackageProbe.Tests\release\OfficePackageProbe.Tests.dll" |
    Tee-Object -FilePath "$run\results.txt"
if ($LASTEXITCODE) { throw "Office intake checks failed ($LASTEXITCODE)." }
```

This intake uses the selected filename plus package content type and the internal root Office relationship. It resolves only ordinary unescaped OPC part names and does not extract paths or read document bodies. `MatchingMetadata` must not be used to imply that relationships, macros, archive contents or the declared document body are safe/valid. Downstream adapters still need explicit permission, scoped handling, processing limits and format-specific acceptance. See [work order and installed exits](../../../DOCUMENTS_OFFICE_DELIVERY.md) and [initial exact receipt](../../../SPRINT_TRACKER.md#office-delivery-evidence).
