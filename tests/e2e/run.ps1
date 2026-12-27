<#
.SYNOPSIS
  实战测试：建一个测试模组，自动开新战役、进入战斗、运行一个场景，按日志判定通过与否。
.DESCRIPTION
  从 -Module 复制出测试模组 vphys_e2e，装好本工程和驱动脚本，再启动游戏。原模组不会被改动。
  测试期间游戏占用屏幕、鼠标和键盘。需要桌面会话，不能在 SSH 或服务里运行。
  需要两台马车和一块空地的场景不适合 -Battle keep（城堡大厅太小）。
  返回 0 表示全部通过，1 表示有失败，2 表示没有跑完。
.EXAMPLE
  .\tests\e2e\run.ps1 -GameDir 'D:\Games\MountBlade Warband'
.EXAMPLE
  .\tests\e2e\run.ps1 -GameDir 'D:\Games\MountBlade Warband' -Arch x86 -Battle streets
.EXAMPLE
  .\tests\e2e\run.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Pendor -NewGameButton 0.144, 0.331
.EXAMPLE
  .\tests\e2e\run.ps1 -GameDir 'D:\Games\MountBlade Warband' -Scenario soak -Seconds 1800
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [string] $Module = 'Native',
    [ValidateSet('x64', 'x86')] [string] $Arch = 'x64',
    [ValidateSet('selftest', 'keys', 'ram', 'soak', 'models', 'custom')] [string] $Scenario = 'selftest',
    [ValidateSet('field', 'streets', 'ladder', 'belfry', 'sally', 'keep', 'raid', 'bandits', 'town')] [string] $Battle = 'field',
    [int] $Seconds = 60,
    [string] $ScenarioFile,
    # 原版物品编号，进战场前给玩家穿上
    [int[]] $Outfit = @(),
    # 野战改在这个场景编号里打，-1 为大地图决定
    [int] $Scene = -1,
    # 战场的时刻，0～23，-1 为大地图决定
    [int] $Hour = -1,
    # 测试自己编译的 DLL 时传 .\build，默认用 dist 里的
    [string] $BinDir,
    # 主菜单「新游戏」的位置，占窗口宽、高的比例。Prophesy of Pendor 用 0.144, 0.331
    [double[]] $NewGameButton = @(0.144, 0.414)
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path (Split-Path $here -Parent) -Parent
. "$here\input.ps1"

$lab = 'vphys_e2e'
$exe = Join-Path $GameDir $(if ($Arch -eq 'x64') { 'mb_warband_wse2_x64.exe' } else { 'mb_warband_wse2.exe' })
$source = Join-Path $GameDir "Modules\$Module"
$target = Join-Path $GameDir "Modules\$lab"
$lua = "$target\lua"
$log = "$lua\vphys.log"
if (-not (Test-Path -LiteralPath $exe)) { throw "找不到 $exe" }
if (-not (Test-Path -LiteralPath "$source\module.ini")) { throw "找不到模组 $source" }
if ($Battle -ne 'field' -and $Module -ne 'Native') { throw '据点战斗用的是原版的据点与任务编号，只能用于 Native。其他模组用 -Battle field。' }
if (Get-Process mb_warband* -ErrorAction SilentlyContinue) { throw '战团正在运行，先退出。' }

# 原版模组里各场战斗的编号：任务模板序号、据点 party、据点存放场景号的 slot。
$sites = @{
    streets = @{ name = 'mst_besiege_inner_battle_town_center'; template = 13; party = 26; slot = 10 }
    ladder  = @{ name = 'mst_castle_attack_walls_ladder'; template = 16; party = 43; slot = 10; garrison = '{37,20}' }
    belfry  = @{ name = 'mst_castle_attack_walls_belfry'; template = 15; party = 43; slot = 10 }
    sally   = @{ name = 'mst_castle_attack_walls_defenders_sally'; template = 14; party = 43; slot = 10 }
    keep    = @{ name = 'mst_besiege_inner_battle_castle'; template = 12; party = 43; slot = 11 }
    raid    = @{ name = 'mst_village_raid'; template = 11; party = 91; slot = 10; garrison = '{37,12}' }
    bandits = @{ name = 'mst_village_attack_bandits'; template = 10; party = 91; slot = 10; garrison = '{37,12}'; visitors = '{0,114,12},{2,25,12}' }
    town    = @{ name = 'mst_town_fight'; template = 48; party = 26; slot = 10
        visitors = '{10,113,1},{11,114,1},{12,113,1},{24,113,1},{2,113,2},{4,113,1},{5,113,2},{6,113,1},{7,113,1},{25,36,1},{26,37,1},{27,37,1}' }
}

function Install-Lab {
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
    Copy-Item -LiteralPath $source $target -Recurse
    if (Test-Path -LiteralPath $lua) { Remove-Item -LiteralPath $lua -Recurse -Force }
    # 从空的 lua 文件夹开始，只带上自制载具
    New-Item -ItemType Directory $lua | Out-Null
    if (Test-Path -LiteralPath "$source\lua\vphys_vehicles.lua") { Copy-Item -LiteralPath "$source\lua\vphys_vehicles.lua" $lua }
    $options = @{ GameDir = $GameDir; Module = $lab }
    if ($BinDir) { $options.BinDir = $BinDir }
    & "$root\tools\install.ps1" @options | Out-Null

    $site = $sites[$Battle]
    $template = if ($site) { $site.name } else { 'mst_lead_charge' }
    $case = @("return {", "    scenario = `"$Scenario`",", "    outfit = { $($Outfit -join ', ') },", "    scene = $Scene, hour = $Hour,", "    seconds = $Seconds,", "    templates = { `"$template`" },", "    party_template = 6,")
    if ($Module -eq 'Native') { $case += '    own = { { 44, 10 }, { 37, 10 } },', '    enemies = { { 37, 16 }, { 68, 8 } },' }
    if ($site) {
        $case += "    site = { template = $($site.template), party = $($site.party), scene_slot = $($site.slot), battle_menu = 44, blocked_menus = { 61, 88, 108 },"
        if ($site.garrison) { $case += "        garrison = { $($site.garrison) }," }
        if ($site.visitors) { $case += "        visitors = { $($site.visitors) }," }
        $case += '    },'
    }
    $case += '}'
    [IO.File]::WriteAllLines("$lua\e2e_case.lua", $case)
    if ($Scenario -eq 'models') {
        $kinds = [regex]::Matches([IO.File]::ReadAllText("$root\config\models.ini"), '(?m)^\[vehicle\.(\w+)\]') | ForEach-Object { $_.Groups[1].Value }
        [IO.File]::WriteAllLines("$lua\e2e_models.txt", [string[]] $kinds)
    }
    Copy-Item "$here\driver.lua" "$lua\e2e_driver.lua"
    Copy-Item $(if ($ScenarioFile) { $ScenarioFile } else { "$here\scenarios\$Scenario.lua" }) "$lua\e2e_scenario.lua"
    # 驱动脚本用到的引擎操作比游戏脚本多，操作码表另外给一份完整的
    Copy-Item "$here\header_operations.py" "$lua\msfiles\header_operations.py" -Force

    $config = [IO.File]::ReadAllText("$lua\vphys_config.lua")
    $config = [regex]::Replace($config, 'templates = \{[^}]*\}', "templates = { `"$template`" }").Replace('debug = false', 'debug = true')
    [IO.File]::WriteAllText("$lua\vphys_config.lua", $config)
    [IO.File]::WriteAllText("$lua\main.lua", "local M = dofile(`"vphys_game.lua`").attach()`r`ndofile(`"e2e_driver.lua`")(M, dofile(`"e2e_case.lua`"))`r`n")
}

# 游戏一直开着日志，要允许对方同时写。
function Read-Shared([string] $Path) {
    $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try { (New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8)).ReadToEnd() } finally { $stream.Dispose() }
}
function Read-Log { if (Test-Path -LiteralPath $log) { Read-Shared $log } else { '' } }

# $Stall 大于 0 时，日志这么多秒没有新内容就算游戏停住。战斗中每 10 秒至少有一行统计。
function Wait-Log([string] $Pattern, [int] $Timeout, [int] $Stall = 0) {
    $until = (Get-Date).AddSeconds($Timeout)
    $size = -1; $grown = Get-Date
    while ((Get-Date) -lt $until) {
        $text = Read-Log
        if ($text -match $Pattern) { return $true }
        if ($text -match 'E2E ERROR|vphys unavailable') { throw "脚本报错，见 $log" }
        if ($game.HasExited) { throw "游戏退出了，代码 $($game.ExitCode)" }
        if ($text.Length -ne $size) { $size = $text.Length; $grown = Get-Date }
        elseif ($Stall -gt 0 -and ((Get-Date) - $grown).TotalSeconds -gt $Stall) {
            $game.Refresh()
            throw "日志 $Stall 秒没有新内容。窗口有响应：$($game.Responding)，在最前面：$(Test-GameFront $game)"
        }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

# 主菜单与对话按钮的位置，占窗口宽、高的比例。
$button = @{ NewGame = $NewGameButton; Continue = 0.333, 0.668; Dialog = 0.486, 0.656; Attack = 0.486, 0.859 }
function Press([string] $Name) { Send-GameClick $game $button[$Name][0] $button[$Name][1] }

function Enter-Battle {
    if (-not (Wait-Log 'E2E ready' 90)) { throw '游戏没有启动到主菜单' }
    Start-Sleep 6
    Set-GameFront $game
    Press NewGame; Start-Sleep 9
    for ($i = 0; $i -lt 8 -and -not (Wait-Log 'character creation skipped' 2); $i++) { Press Continue }
    # 大地图上按住空格让时间走动，遭遇才会触发
    for ($i = 0; $i -lt 6 -and -not (Wait-Log 'map ready' 3); $i++) { Send-GameKey $game 0x39 1500 }
    for ($i = 0; $i -lt 8 -and -not (Wait-Log 'vehicles registered' 4); $i++) {
        Press Dialog; Start-Sleep 2; Press Attack; Start-Sleep 2; Press Continue
    }
    if (-not (Wait-Log 'E2E scenario' 60)) { throw '没有进入战斗' }
}

# 场景 keys 用真实的键盘输入驾驶，走玩家自己的操作路径。扫描码：V 0x2f，W 0x11，D 0x20，空格 0x39。
function Send-DriverKeys {
    if (-not (Wait-Log 'E2E KEYS ready' 20)) { throw '场景 keys 没有就绪' }
    Set-GameFront $game
    Send-GameKey $game 0x2f 120; Start-Sleep 1
    Set-GameKey $game 0x11 $true; Start-Sleep 3
    Set-GameKey $game 0x20 $true; Start-Sleep 2
    Set-GameKey $game 0x20 $false; Set-GameKey $game 0x11 $false
    Send-GameKey $game 0x39 2500
    Send-GameKey $game 0x2f 120; Start-Sleep 1
    Send-GameKey $game 0x11 1500
}

# 场景 custom 让玩家正对货车走两次，每次按住 W 5 秒。
function Send-WalkKeys {
    foreach ($n in 1, 2) {
        if (-not (Wait-Log "E2E CUSTOM walk $n" 30)) { throw "场景 custom 没有开始第 $n 次行走" }
        Set-GameFront $game
        Send-GameKey $game 0x11 5000
    }
}

$game = $null
$status = 2
# 测试用仓库里的物理参数，结束后放回用户自己的
$ini = Join-Path $GameDir 'vphys.ini'
$saved = if (Test-Path -LiteralPath $ini) { [IO.File]::ReadAllBytes($ini) }
try {
    Install-Lab
    # 带自制载具的模组，参数在用户自己的 vphys.ini 里
    $physics = [IO.File]::ReadAllText($(if ($saved -and (Test-Path -LiteralPath "$lua\vphys_vehicles.lua")) { $ini } else { "$root\config\vphys.ini" }))
    if ($Scenario -eq 'models') { $physics += "`n" + [IO.File]::ReadAllText("$root\config\models.ini") }
    [IO.File]::WriteAllText($ini, $physics)
    $settings = Join-Path ([IO.Path]::GetTempPath()) 'vphys_e2e'
    New-Item -ItemType Directory -Force $settings | Out-Null
    [IO.File]::WriteAllText("$settings\rgl_config.ini", "[General]`r`nbFirstRun=false`r`n")
    $game = Start-Process $exe -WorkingDirectory $GameDir -PassThru -ArgumentList "--module $lab --no-intro --config-path `"$settings\\`""
    Enter-Battle
    if ($Scenario -eq 'keys' -and -not $ScenarioFile) { Send-DriverKeys }
    if ($Scenario -eq 'custom' -and -not $ScenarioFile) { Send-WalkKeys }
    if (Wait-Log 'SELFTEST done: \d+ passed|E2E RESULT \d+ passed' $(if ($Scenario -eq 'models') { 900 } else { $Seconds + 120 }) 60) {
        $result = [regex]::Match((Read-Log), '(?:SELFTEST done:|E2E RESULT) (\d+) passed, (\d+) failed')
        $status = if ([int] $result.Groups[1].Value -gt 0 -and $result.Groups[2].Value -eq '0') { 0 } else { 1 }
    }
}
catch { Write-Warning $_.Exception.Message }
finally {
    if ($game -and -not $game.HasExited) { Stop-Process -Id $game.Id -Force; $game.WaitForExit() }
    if ($saved) { [IO.File]::WriteAllBytes($ini, $saved) }
    # 下一次运行会重建测试模组，完整日志另存一份
    if (Test-Path -LiteralPath $log) {
        $kept = Join-Path ([IO.Path]::GetTempPath()) "vphys_e2e\$Module-$Arch-$Battle-$Scenario.log"
        Copy-Item -LiteralPath $log $kept -Force
        Write-Host "完整日志：$kept"
    }
    (Read-Log) -split "`r?`n" | Where-Object { $_ -match 'SELFTEST|E2E|vphys ready|vehicles registered|ERROR' } | ForEach-Object { Write-Host $_ }
}
Write-Host ('{0}：{1} {2} {3} {4}' -f @('通过', '失败', '没有跑完')[$status], $Module, $Arch, $Battle, $Scenario)
exit $status
