param(
  [Parameter(Mandatory = $true)][string]$OutDir,
  [Parameter(Mandatory = $true)][string]$Platform
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = Split-Path $PSScriptRoot -Parent
New-Item -ItemType Directory -Force $OutDir | Out-Null

function Add-ZipItem {
  param(
    [System.IO.Compression.ZipArchive]$Archive,
    [System.IO.FileSystemInfo]$Item,
    [string]$Prefix
  )

  $name = if ($Prefix) { "$Prefix/$($Item.Name)" } else { $Item.Name }
  if ($Item.PSIsContainer) {
    [void]$Archive.CreateEntry("$name/")
    foreach ($child in Get-ChildItem -Force $Item.FullName) {
      Add-ZipItem $Archive $child $name
    }
    return
  }

  $entry = $Archive.CreateEntry($name, [System.IO.Compression.CompressionLevel]::Optimal)
  $source = [System.IO.File]::OpenRead($Item.FullName)
  $destination = $entry.Open()
  try { $source.CopyTo($destination) }
  finally {
    $destination.Dispose()
    $source.Dispose()
  }
}

function New-Package {
  param(
    [string]$Name,
    [bool]$WithCompiler,
    [bool]$WithExamples,
    [bool]$WithZig
  )

  $stage = Join-Path $env:TEMP "luacomp-package-$Name-$Platform"
  Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Force $stage | Out-Null
  try {
    Copy-Item (Join-Path $root "LICENSE") $stage -Force
    Copy-Item (Join-Path $root "README.md") $stage -Force

    if ($WithCompiler) {
      $compiler = $null
      foreach ($candidate in @("luacomp.exe", "luacomp")) {
        $path = Join-Path $root $candidate
        if (Test-Path $path) { $compiler = $path; break }
      }
      if (-not $compiler) { throw "compiler not found; run build first" }
      Copy-Item $compiler $stage -Force

      $docs = Join-Path $stage "docs"
      New-Item -ItemType Directory -Force $docs | Out-Null
      Copy-Item -Recurse -Force (Join-Path $root "docs\*") $docs
    }

    if ($WithZig) {
      $zigSource = Join-Path $root "toolchain/zig"
      if (-not (Test-Path (Join-Path $zigSource "zig.exe"))) { throw "bundled Zig not found; prepare toolchain/zig before making -full archives" }
      $zigDestination = Join-Path $stage "toolchain/zig"
      New-Item -ItemType Directory -Force $zigDestination | Out-Null
      Copy-Item (Join-Path $zigSource "zig.exe") $zigDestination -Force
      if (Test-Path (Join-Path $zigSource "LICENSE")) { Copy-Item (Join-Path $zigSource "LICENSE") $zigDestination -Force }
    }

    if ($WithExamples) {
      $examples = Join-Path $stage "examples"
      New-Item -ItemType Directory -Force $examples | Out-Null
      Copy-Item -Recurse -Force (Join-Path $root "examples\*") $examples
    }

    $zip = Join-Path $OutDir "$Name-$Platform.zip"
    Remove-Item -Force $zip -ErrorAction SilentlyContinue
    $archive = [System.IO.Compression.ZipFile]::Open($zip, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
      foreach ($item in Get-ChildItem -Force $stage) {
        Add-ZipItem $archive $item ""
      }
    }
    finally { $archive.Dispose() }
    Write-Host "packaged $zip"
  }
  finally {
    Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
  }
}

New-Package -Name "luacomp" -WithCompiler $true -WithExamples $false -WithZig $false
New-Package -Name "luacomp-full" -WithCompiler $true -WithExamples $false -WithZig $true
New-Package -Name "luacomp-examples" -WithCompiler $true -WithExamples $true -WithZig $false
New-Package -Name "examples" -WithCompiler $false -WithExamples $true -WithZig $false

[executed on device: mac.local (effa804b-2506-43be-be11-e66a5653a621)]