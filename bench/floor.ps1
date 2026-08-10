<#
.SYNOPSIS
    Measures the theoretical floor for an AL compile-only build: resolve symbols from
    Microsoft's public NuGet feeds, fetch the AL compiler from nuget.org, compile.

    No BC artifacts, no container, no BcContainerHelper. Prints a phase table in ms.
#>
param(
    [string] $AppFolder = "HelloApp",
    [string] $Country = "us",
    [string] $OutFolder = ".output"
)

$errorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
Set-StrictMode -Version 2.0

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$phases = [ordered]@{}
$last = 0
function Mark([string]$name) {
    $now = $sw.ElapsedMilliseconds
    $script:phases[$name] = $now - $script:last
    $script:last = $now
    Write-Host ("{0,-34} {1,7} ms   (t+{2} ms)" -f $name, $script:phases[$name], $now)
}

$MSFeed = 'https://dynamicssmb2.pkgs.visualstudio.com/571e802d-b44b-45fc-bd41-4cfddec73b44/_packaging/b656b10c-3de0-440c-900c-bc2e4e86d84c/nuget/v3/flat2'
$NuGetOrg = 'https://api.nuget.org/v3-flatcontainer'

$work = Join-Path ([System.IO.Path]::GetTempPath()) "alfloor"
if (Test-Path $work) { Remove-Item $work -Recurse -Force }
$pkgDir = Join-Path $work 'pkg'
$symbolsDir = Join-Path $work 'symbols'
$compilerDir = Join-Path $work 'compiler'
$null = New-Item $pkgDir -ItemType Directory -Force
$null = New-Item $symbolsDir -ItemType Directory -Force
$null = New-Item $compilerDir -ItemType Directory -Force

function Get-Versions([string]$indexUrl) {
    (Invoke-RestMethod -Uri $indexUrl -Method Get).versions
}
function Newest([string[]]$versions, [switch]$StableOnly) {
    $v = $versions
    if ($StableOnly) { $v = @($v | Where-Object { $_ -notlike '*-*' }) }
    @($v | Sort-Object { [Version](($_ -split '-')[0]) })[-1]
}

# ── 1. resolve the two package indexes in parallel ────────────────────────────
$appPkg = "microsoft.application.$Country.symbols"
$alcPkg = "microsoft.dynamics.businesscentral.development.tools"
$appIdxJob = Start-ThreadJob -ScriptBlock { param($u) (Invoke-RestMethod -Uri $u).versions } -ArgumentList "$MSFeed/$appPkg/index.json"
$alcIdxJob = Start-ThreadJob -ScriptBlock { param($u) (Invoke-RestMethod -Uri $u).versions } -ArgumentList "$NuGetOrg/$alcPkg/index.json"
$appVersions = @($appIdxJob | Receive-Job -Wait -AutoRemoveJob)
$alcVersions = @($alcIdxJob | Receive-Job -Wait -AutoRemoveJob)
$appVersion = Newest $appVersions
$alcVersion = Newest $alcVersions -StableOnly
Mark "1. resolve feed indexes"
Write-Host "   application symbols: $appPkg/$appVersion"
Write-Host "   compiler:            $alcPkg/$alcVersion"

# ── 2. fetch the umbrella package to learn the dependency closure ─────────────
$umbrella = Join-Path $pkgDir 'umbrella.nupkg'
Invoke-WebRequest -Uri "$MSFeed/$appPkg/$appVersion/$appPkg.$appVersion.nupkg" -OutFile $umbrella
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($umbrella)
try {
    $entry = $zip.Entries | Where-Object { $_.Name -eq 'manifest.nuspec' }
    $reader = New-Object System.IO.StreamReader($entry.Open())
    $nuspec = [xml]$reader.ReadToEnd()
    $reader.Dispose()
}
finally { $zip.Dispose() }
$deps = @($nuspec.package.metadata.dependencies.dependency | ForEach-Object { $_.id })
Mark "2. resolve dependency closure"
Write-Host "   closure: $($deps -join ', ')"

# ── 3. download compiler + every symbol package, all in parallel ──────────────
$downloads = @(@{ url = "$NuGetOrg/$alcPkg/$alcVersion/$alcPkg.$alcVersion.nupkg"; file = (Join-Path $pkgDir 'alc.nupkg') })
$i = 0
foreach ($dep in $deps) {
    $id = $dep.ToLowerInvariant()
    if ($id -eq 'microsoft.platform.symbols') {
        $depVersion = Newest (Get-Versions "$MSFeed/$id/index.json")
    }
    else {
        $depVersion = $appVersion
    }
    $downloads += @{ url = "$MSFeed/$id/$depVersion/$id.$depVersion.nupkg"; file = (Join-Path $pkgDir "dep$i.nupkg") }
    $i++
}
$dlJobs = $downloads | ForEach-Object {
    Start-ThreadJob -ScriptBlock { param($u, $f) Invoke-WebRequest -Uri $u -OutFile $f } -ArgumentList $_.url, $_.file
}
$dlJobs | Receive-Job -Wait -AutoRemoveJob | Out-Null
$bytes = (Get-ChildItem $pkgDir -File | Measure-Object -Property Length -Sum).Sum
Mark "3. download packages"
Write-Host "   $($downloads.Count) packages, $([math]::Round($bytes/1MB,2)) MB"

# ── 4. extract ────────────────────────────────────────────────────────────────
foreach ($d in (@(@{ file = $umbrella }) + $downloads)) {
    if ($d.file -like '*alc.nupkg') {
        [System.IO.Compression.ZipFile]::ExtractToDirectory($d.file, $compilerDir)
    }
    else {
        $z = [System.IO.Compression.ZipFile]::OpenRead($d.file)
        try {
            foreach ($e in $z.Entries) {
                if ($e.Name -like '*.app') {
                    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $symbolsDir $e.Name), $true)
                }
            }
        }
        finally { $z.Dispose() }
    }
}
Mark "4. extract"
Write-Host "   symbols: $((Get-ChildItem $symbolsDir -Filter *.app).Count) apps, $([math]::Round((Get-ChildItem $symbolsDir | Measure-Object Length -Sum).Sum/1MB,2)) MB"

# ── 5. compile ────────────────────────────────────────────────────────────────
if (-not (Test-Path $OutFolder)) { $null = New-Item $OutFolder -ItemType Directory -Force }
$alcDll = Join-Path $compilerDir 'tools/net8.0/any/alc.dll'
$appName = (Get-Content (Join-Path $AppFolder 'app.json') -Raw -Encoding UTF8 | ConvertFrom-Json).name
$outFile = Join-Path $OutFolder "$appName.app"
& dotnet $alcDll "/project:$AppFolder" "/packagecachepath:$symbolsDir" "/out:$outFile" | Write-Host
if ($LASTEXITCODE -ne 0) { throw "alc failed with exit code $LASTEXITCODE" }
Mark "5. compile"

Write-Host ""
Write-Host "================ TOTAL: $($sw.ElapsedMilliseconds) ms ================"
Write-Host "output: $outFile ($((Get-Item $outFile).Length) bytes)"
Write-Host ""
Write-Host "runner: $([System.Environment]::ProcessorCount) vCPU / os=$($PSVersionTable.OS)"
