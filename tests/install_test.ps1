<#
.SYNOPSIS
  安装脚本的测试：在临时目录里搭一个只有必要文件的游戏目录，依次安装、添加载具、重复安装、卸载，不启动游戏。
.DESCRIPTION
  从 -GameDir 复制 WSE2 的程序、Lua DLL 和 -Module 的几个文本文件，不改动 -GameDir。返回 0 表示全部通过。
.EXAMPLE
  .\tests\install_test.ps1 -GameDir 'D:\Games\MountBlade Warband'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [string] $Module = 'Native',
    [string] $BinDir
)
$ErrorActionPreference = 'Stop'
$tools = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools'
$export = Join-Path (Split-Path $PSScriptRoot -Parent) 'examples\vehicles\export'
$game = Join-Path ([IO.Path]::GetTempPath()) ('vphys-install-' + [guid]::NewGuid().ToString('n'))
$native = "$game\Modules\Native"
$common = @{ GameDir = $game }
if ($BinDir) { $common.BinDir = $BinDir }
$failures = 0
function Check([bool] $Ok, [string] $Name) {
    if (-not $Ok) { $script:failures++ }
    Write-Host "$(if ($Ok) { 'PASS' } else { 'FAIL' })  $Name"
}
function Get-Hashes([string] $Folder) { Get-ChildItem -LiteralPath $Folder -Recurse -File | ForEach-Object { "$($_.FullName.Substring($Folder.Length)) $((Get-FileHash -LiteralPath $_.FullName).Hash)" } }
# 编号表里的编号应当等于条目在 txt 里的次序
function Get-Order([string] $File, [string] $Pattern, [string] $Name) {
    [array]::IndexOf([string[]]@([IO.File]::ReadLines($File) | ForEach-Object { if ($_ -match $Pattern) { $Matches[1] } }), $Name)
}
$props = '^\s*(spr_\w+)\s'
$anims = '^\s*([A-Za-z_]\w*)\s+\d+\s+\d+(\s+\d+)?\s*$'

try {
    New-Item -ItemType Directory $native | Out-Null
    foreach ($pair in @('mb_warband_wse2.exe', 'lua51'), @('mb_warband_wse2_x64.exe', 'lua5164')) {
        if (-not (Test-Path -LiteralPath "$GameDir\$($pair[0])")) { continue }
        Copy-Item -LiteralPath "$GameDir\$($pair[0])" $game
        $original = "$GameDir\$($pair[1])_wse2.dll", "$GameDir\$($pair[1]).dll" | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        Copy-Item -LiteralPath $original "$game\$($pair[1]).dll"
    }
    foreach ($file in 'module.ini', 'scene_props.txt', 'sounds.txt', 'particle_systems.txt', 'actions.txt') {
        $source = "$GameDir\Modules\$Module\$file"
        Copy-Item -LiteralPath $(if (Test-Path -LiteralPath "$source.before_vphys") { "$source.before_vphys" } else { $source }) "$native\$file"
    }
    $before = Get-Hashes $game

    & "$tools\install.ps1" @common 6>$null
    Check (Test-Path "$native\lua\msfiles\ID_scene_props.py") 'install writes the id tables'

    # 在已经装过的模组上复制出新模组，编号表要跟着更新
    $new = "$game\Modules\custom"
    & "$tools\add_vehicles.ps1" @common -From $export -NewModule custom 6>$null
    $table = [IO.File]::ReadAllLines("$new\lua\msfiles\ID_scene_props.py")
    Check ($table -contains "spr_vphys_wagon=$(Get-Order "$new\scene_props.txt" $props 'spr_vphys_wagon')") 'a copied module gets ids for the new props'
    Check ([IO.File]::ReadAllLines("$new\lua\msfiles\ID_animations.py") -contains "anim_vphys_sit=$(Get-Order "$new\actions.txt" $anims 'vphys_sit')") 'and for the sitting animation'
    Check ([regex]::Matches([IO.File]::ReadAllText("$game\vphys.ini"), '(?m)^\[vehicle\.vphys_').Count -eq 7) 'vphys.ini has the seven vehicles'

    $first = Get-Hashes $new
    & "$tools\add_vehicles.ps1" @common -From $export -NewModule custom 6>$null
    Check (-not (Compare-Object $first (Get-Hashes $new))) 'running the same command again changes nothing'

    # 自己的导出文件夹里没有坐姿动作时自动带上
    $mine = "$game\mine"
    New-Item -ItemType Directory $mine | Out-Null
    Get-ChildItem -LiteralPath $export -Exclude 'vphys_anim.*' | Copy-Item -Destination $mine
    & "$tools\add_vehicles.ps1" @common -From $mine -NewModule mine 6>$null
    Check ((Test-Path "$game\Modules\mine\Resource\vphys_anim.brf") -and (Get-Order "$game\Modules\mine\actions.txt" $anims 'vphys_sit') -ge 0) 'the sitting animation comes along'
    $lua = "$mine\vphys_vehicles.lua"
    [IO.File]::WriteAllText($lua, [IO.File]::ReadAllText($lua).Replace('anim_vphys_sit', 'anim_no_such'))
    $message = try { & "$tools\add_vehicles.ps1" @common -From $mine -NewModule mine 6>$null } catch { "$_" }
    Check ($message -match 'no_such') 'an unknown animation is reported'

    # 重新编译后新增的 prop
    [IO.File]::AppendAllText("$native\scene_props.txt", "`r`nspr_added 0 0 none none 0`r`n")
    & "$tools\install.ps1" @common 6>$null
    Check ([IO.File]::ReadAllLines("$native\lua\msfiles\ID_scene_props.py") -contains "spr_added=$(Get-Order "$native\scene_props.txt" $props 'spr_added')") 'installing again updates the ids'

    # 模组自己的编号表不改动，过期时给出警告
    $own = "$game\Modules\own"
    New-Item -ItemType Directory "$own\lua\msfiles" | Out-Null
    Get-ChildItem -LiteralPath $native -File | Copy-Item -Destination $own
    [IO.File]::WriteAllText("$own\lua\msfiles\ID_sounds.py", "snd_mine = 0`r`n")
    $warnings = & "$tools\install.ps1" @common -Module own 3>&1 6>$null
    Check ([IO.File]::ReadAllText("$own\lua\msfiles\ID_sounds.py") -eq "snd_mine = 0`r`n" -and "$warnings" -match 'ID_sounds') "a module's own table is kept, with a warning"

    # 卸载一个模组不影响其他模组
    foreach ($name in 'mine', 'own', 'custom') { & "$tools\install.ps1" @common -Module $name -Uninstall 6>$null }
    Check ((Get-ChildItem "$game\vphys_x*.dll") -and (Test-Path "$game\vphys.ini") -and -not (Test-Path "$new\lua\vphys_game.lua")) 'uninstalling one module keeps the others working'
    & "$tools\install.ps1" @common -Uninstall 6>$null
    foreach ($name in 'mine', 'own', 'custom') { Remove-Item "$game\Modules\$name" -Recurse }
    Remove-Item $mine -Recurse
    $text = [IO.File]::ReadAllText("$native\scene_props.txt").Replace("`r`nspr_added 0 0 none none 0`r`n", '')
    [IO.File]::WriteAllText("$native\scene_props.txt", $text)
    $left = Compare-Object $before (Get-Hashes $game)
    Check (-not $left) "uninstalling the last one restores every file$(if ($left) { ': ' + ($left.InputObject -join '; ') })"
}
finally { if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force } }
Write-Host $(if ($failures) { "FAILED: $failures" } else { 'OK' })
exit $(if ($failures) { 1 } else { 0 })
