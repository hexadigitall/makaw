#Requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ArtifactDirectory,
    [Parameter(Mandatory)] [string]$OperatorProfile
)
& (Join-Path $PSScriptRoot '..\Register-NativePreview.ps1') -Preview Browser @PSBoundParameters
