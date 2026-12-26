<#
.SYNOPSIS
  生成随模组发放的包：解压覆盖到装有同版本 WSE2 的游戏目录即可使用，玩家不需要运行脚本。
.DESCRIPTION
  从一份能运行该模组的 WSE2 游戏目录取材，不改动它。目录里已有的 vphys.ini、vphys_config.lua 与 main.lua 会一起打包。
.EXAMPLE
  .\tools\package.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module MyMod -Out 'D:\MyMod-vphys.zip'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [Parameter(Mandatory)] [string] $Module,
    [Parameter(Mandatory)] [string] $Out,
    [string] $BinDir,
    # 允许打包未实测过的 WSE2 版本的 Lua DLL。它会随包分发给玩家，使用前先核对来源。
    [switch] $AllowUntested
)
$ErrorActionPreference = 'Stop'

$stage = Join-Path ([IO.Path]::GetTempPath()) ('vphys-' + [guid]::NewGuid().ToString('n'))
$source = Join-Path $GameDir "Modules\$Module"
$target = Join-Path $stage "Modules\$Module"
New-Item -ItemType Directory -Force "$target\lua" | Out-Null
try {
    # 安装脚本校验和生成编号表所需的文件，打包前移走。
    $borrowed = @{}
    # 只取有对应程序的 Lua DLL：安装脚本只校验和处理这些，多带的会未经校验进包。
    $programs = @{ 'mb_warband_wse2.exe' = 'lua51'; 'mb_warband_wse2_x64.exe' = 'lua5164' }
    foreach ($exe in $programs.Keys) {
        if (-not (Test-Path -LiteralPath "$GameDir\$exe")) { continue }
        $borrowed["$GameDir\$exe"] = "$stage\$exe"
        foreach ($file in "$($programs[$exe]).dll", "$($programs[$exe])_wse2.dll") {
            if (Test-Path -LiteralPath "$GameDir\$file") { Copy-Item -LiteralPath "$GameDir\$file" $stage }
        }
    }
    foreach ($name in 'module.ini', 'scene_props.txt', 'sounds.txt', 'particle_systems.txt', 'actions.txt') { $borrowed["$source\$name"] = "$target\$name" }
    foreach ($file in $borrowed.Keys) { Copy-Item -LiteralPath $file $borrowed[$file] }

    if (Test-Path -LiteralPath "$source\lua") { Copy-Item "$source\lua\*" "$target\lua" -Recurse }
    if (Test-Path -LiteralPath "$GameDir\vphys.ini") { Copy-Item -LiteralPath "$GameDir\vphys.ini" $stage }

    $options = @{ GameDir = $stage; Module = $Module; TestedOnly = -not $AllowUntested }
    if ($BinDir) { $options.BinDir = $BinDir }
    & "$PSScriptRoot\install.ps1" @options 6>$null

    # 载具的 sokf_moveable 由安装脚本补上时，模组自己的 scene_props.txt 没有它，把补好的带进包。
    if (Select-String -LiteralPath "$target\lua\vphys_installed.txt" -Pattern '^sokf_moveable ' -Quiet) {
        $borrowed.Remove("$source\scene_props.txt")
        Write-Warning "模组的载具 prop 缺 sokf_moveable，包里带上了补好的 scene_props.txt。在 module_scene_props.py 里加上这个标志、重新编译并安装后再打包，就不需要带它。"
    }
    foreach ($file in $borrowed.Values) { Remove-Item -LiteralPath $file }
    if (Test-Path "$target\lua\vphys.log") { Remove-Item "$target\lua\vphys.log" }
    if (Test-Path -LiteralPath $Out) { throw "$Out 已存在。" }
    Compress-Archive -Path "$stage\*" -DestinationPath $Out
    Get-ChildItem $stage -Recurse -File | ForEach-Object { $_.FullName.Substring($stage.Length + 1) }
    Write-Host "已生成 $Out"
}
finally { Remove-Item -LiteralPath $stage -Recurse -Force }
