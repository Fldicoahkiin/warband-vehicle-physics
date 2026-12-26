<#
.SYNOPSIS
  启动测试：打开游戏到主菜单，确认代理 DLL、物理引擎和脚本都已加载，然后关闭。
.DESCRIPTION
  先用 tools\install.ps1 装好再运行。不点击界面，也不进入战斗，约 20 秒。
  目录里有几种位数的 WSE2 程序就各测一遍。返回 0 表示全部通过。
.EXAMPLE
  .\tests\smoke.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [string] $Module = 'Native',
    [int] $Timeout = 90
)
$ErrorActionPreference = 'Stop'
$log = Join-Path $GameDir "Modules\$Module\lua\vphys.log"
if (Get-Process mb_warband* -ErrorAction SilentlyContinue) { throw '战团正在运行，先退出。' }

# 游戏一直开着日志，要允许对方同时写。
function Read-Shared([string] $Path) {
    $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try { (New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8)).ReadToEnd() } finally { $stream.Dispose() }
}

$failed = 0
$ran = 0
foreach ($bits in 64, 32) {
    $exe = Join-Path $GameDir $(if ($bits -eq 64) { 'mb_warband_wse2_x64.exe' } else { 'mb_warband_wse2.exe' })
    if (-not (Test-Path -LiteralPath $exe)) { continue }
    $ran++
    if (Test-Path -LiteralPath $log) { Remove-Item -LiteralPath $log }
    $game = Start-Process $exe -WorkingDirectory $GameDir -ArgumentList "--module `"$Module`" --no-intro" -PassThru
    $text = ''
    try {
        $until = (Get-Date).AddSeconds($Timeout)
        while ((Get-Date) -lt $until -and -not $game.HasExited -and $text -notmatch 'attached to|vphys unavailable') {
            Start-Sleep -Milliseconds 500
            if (Test-Path -LiteralPath $log) { $text = Read-Shared $log }
        }
        # 加载完后再停留几秒，确认没有随后崩溃
        if ($text -match 'attached to') { Start-Sleep 5 }
        $ok = $text -match "vphys ready: .*$bits-bit" -and $text -match 'attached to' -and -not $game.HasExited
    }
    finally { if (-not $game.HasExited) { Stop-Process -Id $game.Id -Force; $game.WaitForExit() } }
    Write-Host ("{0}  {1} 位" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $bits)
    if ($text) { Write-Host $text.TrimEnd() } else { Write-Host '没有生成 vphys.log。' }
    if (-not $ok) { $failed++ }
}
if (-not $ran) { throw "$GameDir 里没有 WSE2 的程序" }
exit [int]($failed -gt 0)
