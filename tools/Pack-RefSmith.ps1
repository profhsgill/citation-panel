# Pack-RefSmith.ps1 - makes the RefSmith zip.
#
# The shared JavaScript files have ONE master copy, in docs/js. Edit only the master.
# This script:
#   1. copies each master into the Windows and Mac collectors (Windows copies get Windows line endings),
#      with a first line saying it is a copy;
#   2. compares every copy with its master and stops, naming the file, if any copy differs;
#   3. writes that version into each collector's files\version.txt (shown on the collector's About tab);
#   4. makes RefSmith-<version>.zip (version from docs/version.json) in the folder given, by default
#      the folder that holds the citation-panel folder.
#
# Run:  powershell -ExecutionPolicy Bypass -File tools\Pack-RefSmith.ps1 [-OutDir <folder>]

param([string]$OutDir = '')

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Split-Path -Parent $repo }

$masters = @('parsers.js', 'refsmith-core.js')
$targets = @(
  @{ dir = (Join-Path $repo 'windows/2 Collector/files'); crlf = $true },
  @{ dir = (Join-Path $repo 'mac/2 Collector/files');     crlf = $false }
)
$noBom = New-Object System.Text.UTF8Encoding $false

function Get-Header([string]$name) { return "/* Copy of docs/js/$name, written by tools/Pack-RefSmith.ps1. Edit the master, not this copy. */" }
function Read-Lf([string]$path) { return ([System.IO.File]::ReadAllText($path, $noBom)) -replace "`r`n", "`n" }

# 1. copy
foreach ($name in $masters) {
  $master = Join-Path $repo "docs/js/$name"
  if (-not (Test-Path -LiteralPath $master)) { throw "Master not found: $master" }
  $text = (Get-Header $name) + "`n" + (Read-Lf $master)
  foreach ($t in $targets) {
    $copy = Join-Path $t.dir $name
    # say so when a copy is replaced: an edit made in a copy instead of the master would otherwise vanish unseen
    if ((Test-Path -LiteralPath $copy) -and (Read-Lf $copy) -ne $text) { Write-Output "Replaced with docs/js/$name : $copy" }
    $out = $text; if ($t.crlf) { $out = $out -replace "`n", "`r`n" }
    [System.IO.File]::WriteAllText($copy, $out, $noBom)
  }
}

# 2. check
$bad = @()
foreach ($name in $masters) {
  $want = Read-Lf (Join-Path $repo "docs/js/$name")
  foreach ($t in $targets) {
    $copy = Join-Path $t.dir $name
    $have = Read-Lf $copy
    $head = (Get-Header $name) + "`n"
    if (-not $have.StartsWith($head)) { $bad += "$copy (first line is not the copy line)"; continue }
    if ($have.Substring($head.Length) -ne $want) { $bad += "$copy (differs from docs/js/$name)" }
    elseif ($t.crlf -and ([System.IO.File]::ReadAllText($copy, $noBom) -match "[^`r]`n")) { $bad += "$copy (not all Windows line endings)" }
  }
}
if ($bad.Count) { throw ("Not packed. These copies do not match their master:`n  " + ($bad -join "`n  ")) }

# 3. the version, for the collectors' About tab
$version = (Get-Content -LiteralPath (Join-Path $repo 'docs/version.json') -Raw | ConvertFrom-Json).version
if (-not $version) { throw 'No version in docs/version.json' }
foreach ($t in $targets) { [System.IO.File]::WriteAllText((Join-Path $t.dir 'version.txt'), $version, $noBom) }

# 4. zip
$zip = Join-Path $OutDir "RefSmith-$version.zip"
if (Test-Path -LiteralPath $zip) { throw "Not packed. $zip already exists." }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory($repo, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $true)
Write-Output "Copies match their masters. Made $zip"
