<#
.SYNOPSIS
    Isolates WHY compiling against a NuGet-built compiler folder is faster than
    compiling against an artifact-built one.

    Two things differ between the paths:
      1. the artifact path passes --assemblyprobingpaths (4 folders, one of which is
         the full Service folder)
      2. the artifact path's --packagecachepath holds every app in the artifact, the
         NuGet path's holds only the dependency closure

    Four configurations, same runner, same apps, same compiler invocation otherwise:
      A  artifact folder + probing paths      (what AL-Go does today)
      B  artifact folder, no probing paths
      C  nuget folder,    no probing paths    (what the replacement does)
      A2 repeat of A, to show whether ordering/warm-up is skewing the result
#>
param(
    [Parameter(Mandatory = $true)]
    [string] $ALGoPath,
    [string] $ArtifactUrl = "https://bcartifacts-exdbf9fwegejdqak.b02.azurefd.net/sandbox/28.4.53241.53522/us"
)

$errorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
Set-StrictMode -Version 2.0

$actions = Join-Path (Resolve-Path $ALGoPath).Path 'Actions'
. (Join-Path $actions 'AL-Go-Helper.ps1')
DownloadAndImportBcContainerHelper
Import-Module (Join-Path $actions '.Modules/CompilerFolderFromNuGet.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $actions '.Modules/CompileFromWorkspace.psm1') -Force -DisableNameChecking

$settings = @{
    enableCodeCop = $false; enableUICop = $false
    enableAppSourceCop = $false; enablePerTenantExtensionCop = $true
    CustomCodeCops = @()
}
$analyzers = @(Get-CodeAnalyzers -Settings $settings)

Write-Host "=== building both compiler folders ==="
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$artifactFolder = New-BcCompilerFolder -artifactUrl $ArtifactUrl -cacheFolder (Join-Path ([System.IO.Path]::GetTempPath()) 'artifactcache')
Write-Host ("  artifact compiler folder  {0,7} ms" -f $sw.ElapsedMilliseconds)

$sw.Restart()
$nugetFolder = New-BcCompilerFolderFromNuGet -ArtifactUrl $ArtifactUrl -CompilerFolder (Join-Path ([System.IO.Path]::GetTempPath()) 'nugetcompiler') `
    -AppFolders @('AppA', 'AppB', 'TestApp' | ForEach-Object { Join-Path (Get-Location) $_ })
Write-Host ("  nuget compiler folder     {0,7} ms" -f $sw.ElapsedMilliseconds)

$artifactSymbols = Join-Path $artifactFolder 'symbols'
$nugetSymbols = Join-Path $nugetFolder 'symbols'
Write-Host ("  artifact package cache: {0} .app files" -f (Get-ChildItem $artifactSymbols -Filter *.app -ErrorAction SilentlyContinue).Count)
Write-Host ("  nuget package cache:    {0} .app files" -f (Get-ChildItem $nugetSymbols -Filter *.app -ErrorAction SilentlyContinue).Count)

$probing = @(Get-AssemblyProbingPaths -CompilerFolder $artifactFolder)
Write-Host "  probing paths: $($probing.Count)"

function Measure-Compile {
    param([string] $Label, [string] $CompilerFolder, [string[]] $ProbingPaths)

    # AL-Go compiles with --outfolder pointing at the package cache, so that AppA is
    # available to AppB and to TestApp. Mirror that exactly.
    $out = Join-Path $CompilerFolder 'symbols'
    $logs = Join-Path ([System.IO.Path]::GetTempPath()) "logs-$Label"
    Remove-Item $logs -Recurse -Force -ErrorAction SilentlyContinue
    New-Item $logs -ItemType Directory -Force | Out-Null

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Build-AppsInWorkspace -Folders @('AppA', 'AppB') -CompilerFolder $CompilerFolder -OutFolder $out `
        -LogDirectory $logs -Analyzers $analyzers -MaxCpuCount ([System.Environment]::ProcessorCount) `
        -AssemblyProbingPaths $ProbingPaths -AppType 'app' | Out-Null
    $appsMs = $sw.ElapsedMilliseconds

    $sw.Restart()
    Build-AppsInWorkspace -Folders @('TestApp') -CompilerFolder $CompilerFolder -OutFolder $out `
        -LogDirectory $logs -Analyzers @() -MaxCpuCount ([System.Environment]::ProcessorCount) `
        -AssemblyProbingPaths $ProbingPaths -AppType 'testApp' | Out-Null
    $testMs = $sw.ElapsedMilliseconds

    Write-Host ("RESULT {0,-3} AppA+AppB {1,6} ms | TestApp {2,6} ms | total {3,6} ms" -f $Label, $appsMs, $testMs, ($appsMs + $testMs))
}

Write-Host ""
Write-Host "=== compiles ==="
Measure-Compile -Label 'A'  -CompilerFolder $artifactFolder -ProbingPaths $probing
Measure-Compile -Label 'B'  -CompilerFolder $artifactFolder -ProbingPaths @()
Measure-Compile -Label 'C'  -CompilerFolder $nugetFolder    -ProbingPaths @()
Measure-Compile -Label 'A2' -CompilerFolder $artifactFolder -ProbingPaths $probing

Write-Host ""
Write-Host "runner: $([System.Environment]::ProcessorCount) vCPU / $($PSVersionTable.OS)"
