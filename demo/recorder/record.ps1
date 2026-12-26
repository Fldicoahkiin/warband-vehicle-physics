<#
.SYNOPSIS
  录制一组演示镜头：运行端到端测试并同时录屏、录音，得到同名的 .mp4、.wav、.film。
.DESCRIPTION
  画面用 ffmpeg 的 ddagrab 录主显示器，声音用 loopback.exe 录系统混音。录制从启动游戏开始，
  因此开头包含菜单；.film 里的时间与录像差一个常数，对齐后填进 demo/render/shots.py 的 OFFSET。
.EXAMPLE
  .\demo\recorder\record.ps1 -GameDir 'D:\Games\MountBlade Warband' -Shots field -Seconds 260 -Out D:\footage
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [Parameter(Mandatory)] [ValidateSet('field', 'ram', 'town', 'freeze', 'horse', 'battle')] [string] $Shots,
    [Parameter(Mandatory)] [string] $Out,
    [int] $Seconds = 240,
    [ValidateSet('x64', 'x86')] [string] $Arch = 'x64'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path (Split-Path $here -Parent) -Parent
$ffmpeg = (Get-Command ffmpeg).Source
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).Path

if (Get-Process mb_warband* -ErrorAction SilentlyContinue) { throw '战团正在运行，先退出。' }
$scenario = Join-Path $Out "$Shots.lua"
[IO.File]::WriteAllText($scenario, [IO.File]::ReadAllText("$here\shots\$Shots.lua") + "`n" + [IO.File]::ReadAllText("$here\film.lua"))

$screen = Start-Process $ffmpeg -PassThru -WindowStyle Hidden -ArgumentList '-y', '-v', 'error', '-f', 'lavfi', '-i',
    'ddagrab=output_idx=0:framerate=60:draw_mouse=0,hwdownload,format=bgra', '-t', $Seconds, '-vf', 'scale=1920:-2',
    '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '17', '-pix_fmt', 'yuv420p', "`"$Out\$Shots.mp4`""
$sound = if (Test-Path "$here\loopback.exe") { Start-Process "$here\loopback.exe" -PassThru -WindowStyle Hidden -ArgumentList $Seconds, "`"$Out\$Shots.wav`"" }
else { Write-Warning '没有 loopback.exe，不录声音。先编译 loopback.c。' }

$done = $false
try {
    $battle = if ($Shots -eq 'town') { 'streets' } else { 'field' }
    & "$root\tests\e2e\run.ps1" -GameDir $GameDir -Arch $Arch -Battle $battle -Seconds $Seconds -ScenarioFile $scenario
    $status = $LASTEXITCODE
    Copy-Item (Join-Path $GameDir 'Modules\vphys_e2e\lua\film.txt') "$Out\$Shots.film"
    $done = $true
}
finally {
    # 正常结束时等录像写完；中途出错就停掉自己启动的录制
    foreach ($p in $screen, $sound) { if ($p -and -not $p.HasExited) { if ($done) { $p.WaitForExit() } else { Stop-Process -Id $p.Id -Force } } }
}
exit $status
