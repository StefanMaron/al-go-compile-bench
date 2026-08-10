<#
.SYNOPSIS
    Attributes the time AL-Go's ReadSettings action spends, which is ~8-16s per job on a
    hosted runner while doing nothing but merging a handful of small JSON files.
#>
param([Parameter(Mandatory = $true)][string] $ALGoPath)
$errorActionPreference = "Stop"; $ProgressPreference = "SilentlyContinue"; Set-StrictMode -Version 2.0

$actions = Join-Path (Resolve-Path $ALGoPath).Path 'Actions'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
function Mark($name) { Write-Host ("{0,-42} {1,7} ms" -f $name, $sw.ElapsedMilliseconds); $sw.Restart() }

Mark "process start -> first statement"
. (Join-Path $actions 'AL-Go-Helper.ps1')
Mark "dot-source AL-Go-Helper.ps1"
Import-Module (Join-Path $actions 'TelemetryHelper.psm1') -Force
Mark "Import-Module TelemetryHelper.psm1"
Import-Module (Join-Path $actions '.Modules/DebugLogHelper.psm1') -Force
Mark "Import-Module DebugLogHelper.psm1"
Import-Module (Join-Path $actions '.Modules/ReadSettings.psm1') -Force -DisableNameChecking
Mark "Import-Module ReadSettings.psm1"
$settings = ReadSettings -project '.' -buildMode 'Default' -workflowName 'CI/CD'
Mark "ReadSettings (merge the JSON files)"
Write-Host "settings keys: $($settings.Keys.Count)"
