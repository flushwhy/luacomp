$ErrorActionPreference = 'Stop'
$toolsDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$url = 'https://github.com/flushwhy/luacomp/releases/download/__TAG__/luacomp-windows.zip'
Get-ChocolateyWebFile -PackageName 'luacomp' -FileFullPath (Join-Path $toolsDir 'luacomp.zip') -Url $url -Checksum '__SHA256__' -ChecksumType 'sha256'
Get-ChocolateyUnzip -FileFullPath (Join-Path $toolsDir 'luacomp.zip') -Destination $toolsDir
$binary = Join-Path $toolsDir 'luacomp.exe'
if (!(Test-Path $binary)) { throw 'luacomp.exe was not found in the release archive.' }
Install-BinFile -Name 'luacomp' -Path $binary
Write-Warning 'LuaComp requires llvm-mingw on PATH for its clang/LLVM toolchain.'
