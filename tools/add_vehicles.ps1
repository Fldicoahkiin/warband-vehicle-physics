<#
.SYNOPSIS
  把 blender_export.py 导出的载具装进一个编译好的模组，不需要模组源码。
.DESCRIPTION
  复制资源包、贴图和脚本，在 module.ini、scene_props.txt、vphys.ini 里登记，并更新编号表。
  导出文件夹里有 *.actions.txt 时，用它替换 actions.txt 里一个空闲的 unused_human_anim 动作。
  座位用到示例的坐姿 anim_vphys_sit 时，会自动带上这个动作。
  被改动的模组文件先备份成 *.before_vphys。用 -NewModule 会先复制出一个新模组，原模组不动；再次运行同一条命令就更新它。
  vphys.ini 由所有模组共用，同名的载具会被替换。
.EXAMPLE
  .\tools\add_vehicles.ps1 -GameDir 'D:\Games\MountBlade Warband' -From .\examples\vehicles\export -NewModule vphys_vehicles
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [Parameter(Mandatory)] [string] $From,
    [string] $Module = 'Native',
    [string] $NewModule,
    [string] $BinDir
)
$ErrorActionPreference = 'Stop'
$latin = [Text.Encoding]::GetEncoding(28591)   # 逐字节保留文件其余内容

$packs = @(Get-ChildItem -LiteralPath $From -Filter *.brf)
if (-not $packs) { throw "$From 里没有 .brf，先运行 blender_export.py。" }
# 示例的坐姿动作：座位用到它、导出文件夹里又没有时，从示例里取
$sources = @($From)
$pose = Join-Path (Split-Path $PSScriptRoot -Parent) 'examples\vehicles\export'
$seats = [IO.File]::ReadAllText((Join-Path $From 'vphys_vehicles.lua'))
if ($seats.Contains('"anim_vphys_sit"') -and -not (Test-Path "$From\vphys_anim.actions.txt")) { $packs += Get-Item -LiteralPath "$pose\vphys_anim.brf"; $sources += $pose }
$source = Join-Path $GameDir "Modules\$Module"
if (-not (Test-Path -LiteralPath "$source\module.ini")) { throw "找不到模组 $source" }
if ($NewModule) {
    $target = Join-Path $GameDir "Modules\$NewModule"
    if (-not (Test-Path -LiteralPath $target)) { Copy-Item -LiteralPath $source $target -Recurse }
    elseif (-not (Test-Path -LiteralPath "$target\lua\vphys_vehicles.lua")) { throw "$target 已存在，而且不是用本脚本建的。换个名字，或用 -Module $NewModule 直接装进去。" }
}
else { $NewModule = $Module; $target = $source }

function Edit-File([string] $Path, [scriptblock] $Change) {
    $old = $latin.GetString([IO.File]::ReadAllBytes($Path))
    $new = & $Change $old
    if ($new -ceq $old) { return }
    if (-not (Test-Path -LiteralPath "$Path.before_vphys")) { Copy-Item -LiteralPath $Path "$Path.before_vphys" }
    [IO.File]::WriteAllBytes($Path, $latin.GetBytes($new))
}
function Read-Lines([string] $Filter) {
    Get-ChildItem -LiteralPath $From -Filter $Filter | ForEach-Object { [IO.File]::ReadAllLines($_.FullName) } | Where-Object { $_.Trim() }
}

# 资源与贴图
foreach ($folder in 'Resource', 'Textures', 'lua') { New-Item -ItemType Directory -Force "$target\$folder" | Out-Null }
$packs | Copy-Item -Destination "$target\Resource" -Force
if (Test-Path "$From\*.dds") { Copy-Item "$From\*.dds" "$target\Textures" -Force }
Copy-Item -LiteralPath "$From\vphys_vehicles.lua" "$target\lua" -Force
Edit-File "$target\module.ini" {
    param($text)
    foreach ($pack in $packs) {
        $line = "load_mod_resource = $($pack.BaseName)"
        if ($text -notmatch "(?m)^\s*$([regex]::Escape($line))\s*$") { $text = $text.TrimEnd() + "`r`n$line`r`n" }
    }
    $text
}

# 物件：已有的整行替换，新的加在末尾并更新总数。编号按顺序来，所以不能插在中间
Edit-File "$target\scene_props.txt" {
    param($text)
    foreach ($line in Read-Lines '*.scene_props.txt') {
        $name = $line.Split(' ')[0]
        $old = [regex]::Match($text, "(?m)^[ \t]*$name\s[^\r\n]*")
        if ($old.Success) { $text = $text.Remove($old.Index, $old.Length).Insert($old.Index, "$line"); continue }
        $text = $text.TrimEnd() + "`r`n`r`n`r`n$line`r`n`r`n`r`n"
        $count = [regex]::Match($text, '(?m)\A[^\n]*\n\s*(\d+)')
        $text = $text.Remove($count.Groups[1].Index, $count.Groups[1].Length).Insert($count.Groups[1].Index, [string]([int]$count.Groups[1].Value + 1))
    }
    $text
}

# 动作：占用一个空闲动作的位置，其余动作的编号不变
$actions = @($sources | ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter *.actions.txt } | ForEach-Object { [IO.File]::ReadAllText($_.FullName).TrimEnd() })
if ($actions) {
    Edit-File "$target\actions.txt" {
        param($text)
        foreach ($action in $actions) {
            $name = $action.TrimStart().Split(' ')[0]
            $slot = [regex]::Match($text, "(?m)^[ \t]*$name\s[^\n]*\n[^\r\n]*")
            if (-not $slot.Success) { $slot = [regex]::Matches($text, '(?m)^[ \t]*unused_human_anim_\d+\s[^\n]*\n[^\r\n]*') | Select-Object -Last 1 }
            if (-not $slot) { throw "actions.txt 里没有空闲的 unused_human_anim 动作" }
            $text = $text.Remove($slot.Index, $slot.Length).Insert($slot.Index, " " + $action.TrimStart())
        }
        $text
    }
}

$known = $latin.GetString([IO.File]::ReadAllBytes("$target\actions.txt"))
foreach ($match in [regex]::Matches($seats, 'animation = "anim_(\w+)"')) {
    $name = $match.Groups[1].Value
    if ($known -notmatch "(?m)^\s*$name\s") { throw "座位用到的动作 $name 不在 actions.txt 里。把它的 .brf 和 .actions.txt 放进 $From。" }
}

$options = @{ GameDir = $GameDir; Module = $NewModule }
if ($BinDir) { $options.BinDir = $BinDir }
& "$PSScriptRoot\install.ps1" @options

# 物理参数：已有的小节整段替换
$ini = Join-Path $GameDir 'vphys.ini'
$text = [IO.File]::ReadAllText($ini)
foreach ($file in Get-ChildItem -LiteralPath $From -Filter *.ini) {
    foreach ($section in [regex]::Matches([IO.File]::ReadAllText($file.FullName), '(?ms)^\[(vehicle\.\w+)\].*?(?=^\[|\z)')) {
        $old = [regex]::Match($text, "(?ms)^\[$([regex]::Escape($section.Groups[1].Value))\].*?(?=^\[|^;[^\n]*\n(?:;[^\n]*\n)*\[|\z)")
        $body = $section.Value.TrimEnd() + "`n`n"
        $text = if ($old.Success) { $text.Remove($old.Index, $old.Length).Insert($old.Index, $body) } else { $text.TrimEnd() + "`n`n" + $body }
    }
}
[IO.File]::WriteAllText($ini, $text)

$names = (Read-Lines '*.scene_props.txt' | ForEach-Object { $_.Split(' ')[0] }) -join '、'
$exe = if (Test-Path -LiteralPath "$GameDir\mb_warband_wse2_x64.exe") { 'mb_warband_wse2_x64.exe' } else { 'mb_warband_wse2.exe' }
Write-Host "已把 $names 加进模组 $NewModule。启动：$exe --module $NewModule，进入自定义战斗的战场模式。"
