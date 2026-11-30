param(
    [ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+$')]
    [string]$Version
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (!$Version) {
    $release = Select-String -LiteralPath "$root\appveyor.yml" -Pattern "^version:\s*'([0-9]+\.[0-9]+\.[0-9]+)\.\{build\}'\s*$" | Select-Object -First 1
    if (!$release) { throw "Could not read the release version from appveyor.yml" }
    $Version = $release.Matches[0].Groups[1].Value
}

$manifests = Get-ChildItem -Path "$root\Plugins\*\plugin.json" -File
if (!$manifests) { throw "No bundled plugin manifests found" }
foreach ($file in $manifests) {
    $manifest = [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json
    $manifest.Version = $Version
    [IO.File]::WriteAllText($file.FullName, ($manifest | ConvertTo-Json -Depth 32) + [Environment]::NewLine)
}

$Version
