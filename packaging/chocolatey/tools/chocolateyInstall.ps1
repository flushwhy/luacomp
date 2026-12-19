$ErrorActionPreference = 'Stop'
$toolsDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$url = 'https://github.com/flushwhy/luacomp/releases/download/__TAG__/luacomp-windows.zip'
$zipPath = Join-Path $toolsDir 'luacomp.zip'
Get-ChocolateyWebFile -PackageName 'luacomp' -FileFullPath $zipPath -Url $url -Checksum '__SHA256__' -ChecksumType 'sha256'
Get-ChocolateyUnzip -FileFullPath $zipPath -Destination $toolsDir
Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
$binary = Join-Path $toolsDir 'luacomp.exe'
if (!(Test-Path $binary)) { throw 'luacomp.exe was not found in the release archive.' }
Install-BinFile -Name 'luacomp' -Path $binary
Write-Warning 'LuaComp requires llvm-mingw on PATH for its clang/LLVM toolchain.'
