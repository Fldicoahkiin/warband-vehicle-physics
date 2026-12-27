<#
.SYNOPSIS
  录制一组演示镜头：运行实战测试并同时录屏、录音，得到同名的 .mp4、.wav、.film。
.DESCRIPTION
  画面用 ffmpeg 的 gdigrab 录主显示器，声音用 loopback.exe 录系统混音。录制从启动游戏开始，
  因此开头包含菜单；.film 里的时间与录像差一个常数，对齐后填进 demo/render/shots.py 的 OFFSET。
.EXAMPLE
  .\demo\recorder\record.ps1 -GameDir 'D:\Games\MountBlade Warband' -Shots field -Seconds 260 -Out D:\footage
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [Parameter(Mandatory)] [ValidateSet('field', 'ram', 'town', 'freeze', 'horse', 'battle', 'models')] [string] $Shots,
    [Parameter(Mandatory)] [string] $Out,
    [int] $Seconds = 240,
    # 镜头 models 要用装了示例载具的模组：先运行 tools\add_vehicles.ps1
    [string] $Module = $(if ($Shots -eq 'models') { 'vphys_vehicles' } else { 'Native' }),
    [ValidateSet('x64', 'x86')] [string] $Arch = 'x64',
    # 野战镜头用的场景编号，默认是原版 random_scene_plain
    [int] $Scene = 4,
    # 录屏的范围：宽、高、左、上，单位像素。叠加层按 1920×1080、不缩放的画面计算投影
    [int[]] $Region = @(1920, 1080, 0, 0)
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

$screen = Start-Process $ffmpeg -PassThru -WindowStyle Hidden -ArgumentList '-y', '-v', 'error', '-f', 'gdigrab', '-framerate', 60, '-draw_mouse', 0,
    '-offset_x', $Region[2], '-offset_y', $Region[3], '-video_size', "$($Region[0])x$($Region[1])", '-i', 'desktop', '-t', $Seconds,
    '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '17', '-pix_fmt', 'yuv420p', "`"$Out\$Shots.mp4`""
$sound = if (Test-Path "$here\loopback.exe") { Start-Process "$here\loopback.exe" -PassThru -WindowStyle Hidden -ArgumentList $Seconds, "`"$Out\$Shots.wav`"" }
else { Write-Warning '没有 loopback.exe，不录声音。先编译 loopback.c。' }

$done = $false
try {
    $battle = if ($Shots -eq 'town') { 'streets' } else { 'field' }
    & "$root\tests\e2e\run.ps1" -GameDir $GameDir -Module $Module -Outfit 250, 172, 160, 302 -Scene $Scene -Hour 13 -Arch $Arch -Battle $battle -Seconds $Seconds -ScenarioFile $scenario
    $status = $LASTEXITCODE
    Copy-Item (Join-Path $GameDir 'Modules\vphys_e2e\lua\film.txt') "$Out\$Shots.film"
    $done = $true
}
finally {
    # 正常结束时等录像写完；中途出错就停掉自己启动的录制
    foreach ($p in $screen, $sound) { if ($p -and -not $p.HasExited) { if ($done) { $p.WaitForExit() } else { Stop-Process -Id $p.Id -Force } } }
}
exit $status
