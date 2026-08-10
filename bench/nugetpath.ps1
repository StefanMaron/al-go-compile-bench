<#
.SYNOPSIS
    Measures the symbolsSource=nuGet implementation running through AL-Go's real compile
    path (Build-AppsInWorkspace / altool workspace compile), on a GitHub runner.

    This is the same code CompileApps runs when symbolsSource is 'nuGet'; only AL-Go's
    surrounding job scaffolding (ReadSettings, DetermineArtifactUrl, ...) is left out,
    and that is measured separately by the stock CI/CD runs.
#>
param(
    [Parameter(Mandatory = $true)]
    [string] $ALGoPath,
    [string] $AppFolder = "HelloApp",
    [string] $ArtifactUrl = "https://bcartifacts-exdbf9fwegejdqak.b02.azurefd.net/sandbox/28.4.53241.53504/us",
    [string] $OutFolder = "out"
)

$errorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
Set-StrictMode -Version 2.0

# Import-Module treats a relative path that does not start with ./ as a module NAME,
# so resolve to an absolute path first.
$actions = Join-Path (Resolve-Path $ALGoPath).Path 'Actions'
. (Join-Path $actions 'AL-Go-Helper.ps1')
Import-Module (Join-Path $actions '.Modules/CompilerFolderFromNuGet.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $actions '.Modules/CompileFromWorkspace.psm1') -Force -DisableNameChecking

$sw = [System.Diagnostics.Stopwatch]::StartNew()

$compilerFolder = New-BcCompilerFolderFromNuGet `
    -ArtifactUrl $ArtifactUrl `
    -CompilerFolder (Join-Path ([System.IO.Path]::GetTempPath()) 'nugetcompiler')
$folderMs = $sw.ElapsedMilliseconds
Write-Host ("compiler folder from NuGet   {0,7} ms" -f $folderMs)

if (-not (Test-Path $OutFolder)) { New-Item $OutFolder -ItemType Directory -Force | Out-Null }

# Same analyzer set AL-Go uses by default for a PTE
$settings = @{
    enableCodeCop = $false; enableUICop = $false
    enableAppSourceCop = $false; enablePerTenantExtensionCop = $true
    CustomCodeCops = @()
}
$analyzers = @(Get-CodeAnalyzers -Settings $settings)
Write-Host "analyzers: $($analyzers -join ',')"

$sw.Restart()
$appFiles = Build-AppsInWorkspace `
    -Folders @($AppFolder) `
    -CompilerFolder $compilerFolder `
    -OutFolder $OutFolder `
    -LogDirectory $OutFolder `
    -Analyzers $analyzers `
    -MaxCpuCount ([System.Environment]::ProcessorCount) `
    -AssemblyProbingPaths @() `
    -AppType 'app'
$compileMs = $sw.ElapsedMilliseconds
Write-Host ("Build-AppsInWorkspace        {0,7} ms" -f $compileMs)

Write-Host ""
Write-Host "================ TOTAL: $($folderMs + $compileMs) ms ================"
foreach ($appFile in $appFiles) {
    Write-Host "output: $appFile ($((Get-Item $appFile).Length) bytes)"
}
Write-Host "runner: $([System.Environment]::ProcessorCount) vCPU / $($PSVersionTable.OS)"
$symbols = Join-Path $compilerFolder 'symbols'
Write-Host "symbols staged: $((Get-ChildItem $symbols -Filter *.app).Count) apps, $([math]::Round((Get-ChildItem $symbols | Measure-Object Length -Sum).Sum/1MB,2)) MB"
