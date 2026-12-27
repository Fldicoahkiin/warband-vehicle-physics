<#
.SYNOPSIS
  把 vphys 安装到一份 WSE2 游戏目录，或用 -Uninstall 完整还原。
.EXAMPLE
  .\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $GameDir,
    [string] $Module = 'Native',
    [string] $BinDir,
    [switch] $SelfTest,
    [switch] $TestedOnly,
    [switch] $Uninstall
)
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
# WSE2 的两种程序各用自己的 Lua DLL；目录里有哪个程序就装哪一套。
$targets = @(@(
    @{ Arch = 'x86'; Exe = 'mb_warband_wse2.exe'; Lua = 'lua51' }
    @{ Arch = 'x64'; Exe = 'mb_warband_wse2_x64.exe'; Lua = 'lua5164' }
) | Where-Object { Test-Path -LiteralPath (Join-Path $GameDir $_.Exe) })
foreach ($t in $targets) {
    $t.Bridge = Join-Path $GameDir "$($t.Lua).dll"
    $t.Original = Join-Path $GameDir "$($t.Lua)_wse2.dll"
    $t.Engine = "vphys_$($t.Arch).dll"
}
# 在游戏里实测过的原版 DLL 的 SHA256。其他版本只要导出表匹配也能装，但会给出警告；-TestedOnly 时拒绝。
$tested = @{
    '259E5609FD25B72B64A539CC82697E6803054EFFD81259A591634BC9B069FC4A' = 'WSE2 1.1.1.8 lua51.dll'
    'AA76A612F360ADEAA2A90C6149ECA8768C04A4AE97CC4BC2E79691A13458062A' = 'WSE2 1.1.4.6、1.1.5.0 lua51.dll'
    '62F323BC849986790AD2CB5DB49AF644F7A3CA330386A26E52724F3FB7C9E06B' = 'WSE2 1.1.4.6、1.1.5.0 lua5164.dll'
    '9C7C3FC725B9AC78BB2C3B9287CBBB1EDB671029764C9840A7384901B6DBE537' = 'WSE2 1.1.5.7～1.1.5.9 lua51.dll'
    '5DE855D3518BBD78E83728C280EC63FECDEFDC9C60762B460AD34C5A073C7A61' = 'WSE2 1.1.5.7～1.1.5.9 lua5164.dll'
}
$moduleDir = Join-Path $GameDir "Modules\$Module"
$luaDir = Join-Path $moduleDir 'lua'
$scripts = 'vphys_game.lua', 'vphys_ffi.lua', 'vphys_selftest.lua'
$mainLine = 'dofile("vphys_game.lua").attach()'
$appended = "`r`n$mainLine`r`n"
# 只在不存在时新建的文件。清单只记录名称，卸载时只认这张表里的名称，不使用清单中的路径。
$manifest = Join-Path $luaDir 'vphys_installed.txt'
$optional = [ordered]@{
    'vphys.ini'            = Join-Path $GameDir 'vphys.ini'
    'vphys_config.lua'     = Join-Path $luaDir 'vphys_config.lua'
    'main.lua'             = Join-Path $luaDir 'main.lua'
    'header_operations.py' = Join-Path $luaDir 'msfiles\header_operations.py'
    'ID_scene_props.py'    = Join-Path $luaDir 'msfiles\ID_scene_props.py'
    'ID_sounds.py'         = Join-Path $luaDir 'msfiles\ID_sounds.py'
    'ID_particle_systems.py' = Join-Path $luaDir 'msfiles\ID_particle_systems.py'
    'ID_animations.py'     = Join-Path $luaDir 'msfiles\ID_animations.py'
}

# 目标不存在时复制并记入清单；已存在时保留用户的版本。
function Add-New([string] $source, [string] $name) {
    if (Test-Path -LiteralPath $optional[$name]) { return }
    Copy-Item -LiteralPath $source $optional[$name]
    [IO.File]::AppendAllText($manifest, "$name`r`n")
}

# 读 PE 文件的位数与导出名称。
function Read-Pe([string] $path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    $pe = [BitConverter]::ToInt32($bytes, 0x3C)
    $machine = [BitConverter]::ToUInt16($bytes, $pe + 4)
    $arch = switch ($machine) { 0x014C { 'x86' } 0x8664 { 'x64' } default { "未知 0x{0:X4}" -f $_ } }
    $optional = $pe + 24
    $directory = $optional + $(if ($machine -eq 0x8664) { 112 } else { 96 })
    $first = $optional + [BitConverter]::ToUInt16($bytes, $pe + 20)
    $sections = for ($i = 0; $i -lt [BitConverter]::ToUInt16($bytes, $pe + 6); $i++) {
        $at = $first + 40 * $i
        , @([BitConverter]::ToInt32($bytes, $at + 12), [BitConverter]::ToInt32($bytes, $at + 16), [BitConverter]::ToInt32($bytes, $at + 20))
    }
    $offset = {
        param($rva)
        foreach ($s in $sections) { if ($rva -ge $s[0] -and $rva -lt $s[0] + $s[1]) { return $rva - $s[0] + $s[2] } }
    }
    $names = @()
    $export = [BitConverter]::ToInt32($bytes, $directory)
    if ($export) {
        $table = & $offset $export
        $list = & $offset ([BitConverter]::ToInt32($bytes, $table + 32))
        $names = for ($i = 0; $i -lt [BitConverter]::ToInt32($bytes, $table + 24); $i++) {
            $start = & $offset ([BitConverter]::ToInt32($bytes, $list + 4 * $i))
            $end = [Array]::IndexOf($bytes, [byte] 0, $start)
            [Text.Encoding]::ASCII.GetString($bytes, $start, $end - $start)
        }
    }
    @{ Arch = $arch; Names = @($names) }
}

# 代理 DLL 的导出项写着“转发到 …_wse2”，以此与 WSE2 自带的 DLL 区分。
function Test-Bridge([string] $path) {
    (Test-Path -LiteralPath $path) -and [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($path)).Contains('_wse2.luaL_newstate')
}

function Get-Built([string] $arch, [string] $file) {
    $folders = if ($BinDir) { "$BinDir\$arch", "$BinDir\$arch\Release" } else { "$root\dist\$arch", "$root\build\$arch\Release" }
    $found = $folders | ForEach-Object { "$_\$file" } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $found) { throw "找不到 $arch 版的 $file。先构建：cmake --preset win-$arch; cmake --build --preset win-$arch" }
    if ((Read-Pe $found).Arch -ne $arch) { throw "$found 不是 $arch 版。" }
    Write-Host "使用 $found"
    $found
}

function Test-Listed([string] $name) { (Test-Path -LiteralPath $manifest) -and [IO.File]::ReadAllLines($manifest) -ccontains $name }

# 由模组的 txt 生成名称到编号的常量表，每次安装都重新生成。WSE2 只接受 name=number 形式的行。
# 模组自己带的表不改动，与 txt 不一致时给出警告。
function Write-Ids([string] $source, [string] $pattern, [string] $name, [string] $prefix = '') {
    $target = $optional[$name]
    $index = 0
    $lines = @(foreach ($line in [IO.File]::ReadLines($source)) {
        if ($line -match $pattern) { "$prefix$($Matches[1])=$index"; $index++ }
    })
    if (Test-Path -LiteralPath $target) {
        $old = [Collections.Generic.HashSet[string]]::new([string[]]([IO.File]::ReadAllLines($target) -replace '\s'))
        $changed = @($lines | Where-Object { -not $old.Contains($_) })
        if (-not (Test-Listed $name)) {
            if ($changed) { Write-Warning "$target 是模组自己的，与 $(Split-Path $source -Leaf) 有 $($changed.Count) 项对不上，例如 $($changed[-1])。重新编译模组后把新的 $name 复制过来。" }
            return
        }
        if (-not $changed -and $old.Count -eq $lines.Count) { return }
    }
    else { [IO.File]::AppendAllText($manifest, "$name`r`n") }
    [IO.File]::WriteAllLines($target, [string[]]$lines)
    Write-Host "生成 $target（$index 项）"
}

# 引擎只为带 sokf_moveable 的 prop 更新人马用的碰撞体。逐行处理 scene_props.txt，按 $change 改写载具的标志。
$sceneProps = Join-Path $moduleDir 'scene_props.txt'
$moveable = 0x10000
function Edit-PropFlags([string[]] $names, [scriptblock] $change) {
    if (-not $names -or -not (Test-Path -LiteralPath $sceneProps)) { return }
    $latin = [Text.Encoding]::GetEncoding(28591)   # 逐字节保留文件其余内容
    $text = $latin.GetString([IO.File]::ReadAllBytes($sceneProps))
    $edited = foreach ($name in $names) {
        $match = [regex]::Match($text, "(?m)^\s*$name\s+(\d+)(?=\s)")
        if (-not $match.Success) { continue }
        $flags = $match.Groups[1]
        $new = & $change ([long] $flags.Value)
        if ($new -eq [long] $flags.Value) { continue }
        $text = $text.Remove($flags.Index, $flags.Length).Insert($flags.Index, "$new")
        $name
    }
    if ($edited) { [IO.File]::WriteAllBytes($sceneProps, $latin.GetBytes($text)) }
    $edited
}

if (Get-Process mb_warband_wse2, mb_warband_wse2_x64 -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($GameDir, 'OrdinalIgnoreCase') }) {
    throw '游戏正在运行，先退出再安装。'
}

if ($Uninstall) {
    # DLL 和 vphys.ini 由所有模组共用，还有别的模组装着时留下，vphys.ini 改由其中一个模组的清单负责。
    $others = @(Get-ChildItem -LiteralPath "$GameDir\Modules" -Directory | Where-Object { $_.Name -ne $Module -and (Test-Path -LiteralPath "$($_.FullName)\lua\vphys_installed.txt") })
    if ($others) {
        if (Test-Listed 'vphys.ini') { [IO.File]::AppendAllText("$($others[0].FullName)\lua\vphys_installed.txt", "vphys.ini`r`n") }
        $optional.Remove('vphys.ini')
    }
    foreach ($t in $targets) {
        if ($others) { break }
        if (-not (Test-Path -LiteralPath $t.Original)) { continue }
        # WSE2 更新后同名位置已是新的原版 DLL，这时只需删掉旧的原版 DLL。
        if ((Test-Path -LiteralPath $t.Bridge) -and -not (Test-Bridge $t.Bridge)) { Remove-Item -LiteralPath $t.Original }
        else { Move-Item -LiteralPath $t.Original $t.Bridge -Force }
    }
    $files = @("$luaDir\vphys.log") + ($scripts | ForEach-Object { "$luaDir\$_" })
    if (-not $others) { $files += "$GameDir\vphys_x86.dll", "$GameDir\vphys_x64.dll" }
    if (Test-Path -LiteralPath $manifest) {
        $listed = [IO.File]::ReadAllLines($manifest)
        $files += @($optional.Keys | Where-Object { $listed -ccontains $_ } | ForEach-Object { $optional[$_] }) + $manifest
        $flagged = @($listed | ForEach-Object { if ($_ -cmatch '^sokf_moveable (spr_\w+)$') { $Matches[1] } })
        Edit-PropFlags $flagged { param($flags) $flags -band -bnot $moveable } | Out-Null
    }
    foreach ($file in $files) { if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file } }
    $main = "$luaDir\main.lua"
    if (Test-Path $main) {
        [IO.File]::WriteAllText($main, [IO.File]::ReadAllText($main).Replace($appended, ''))
    }
    foreach ($dir in "$luaDir\msfiles", $luaDir) {
        if ((Test-Path $dir) -and -not (Get-ChildItem $dir)) { Remove-Item $dir }
    }
    if ($others) { Write-Host "已从模组 $Module 移除 vphys。$($others.Name -join '、') 还在使用，所以保留游戏目录里的 DLL 和 vphys.ini。" }
    else { Write-Host '已还原 WSE2 的 Lua DLL 并移除 vphys。' }
    return
}

if (-not $targets) { throw "$GameDir 里没有 mb_warband_wse2.exe 或 mb_warband_wse2_x64.exe，先安装 WSE2。" }
if (-not (Test-Path "$moduleDir\module.ini")) { throw "找不到模组 $moduleDir" }

# 先检查全部目标，都通过后才动文件。
foreach ($t in $targets) {
    $t.NewBridge = Get-Built $t.Arch "$($t.Lua).dll"
    $t.NewEngine = Get-Built $t.Arch $t.Engine
    # 不是代理 DLL 就是 WSE2 的原版 DLL：首次安装，或 WSE2 更新后覆盖了代理 DLL。
    $t.Fresh = (Test-Path -LiteralPath $t.Bridge) -and -not (Test-Bridge $t.Bridge)
    if (-not $t.Fresh -and -not (Test-Path -LiteralPath $t.Original)) { throw "找不到 WSE2 的 $($t.Lua).dll，重新安装 WSE2。" }
    $source = if ($t.Fresh) { $t.Bridge } else { $t.Original }
    $hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    if (-not $tested.ContainsKey($hash)) {
        $note = "$source 不是实测过的 WSE2 版本（SHA256 $hash）。确认它来自 WSE2 官方发布。"
        if ($TestedOnly) { throw $note }
        Write-Warning $note
    }
    if ($t.Fresh) {
        $known = (Read-Pe $t.NewBridge).Names
        $missing = @((Read-Pe $t.Bridge).Names | Where-Object { $known -cnotcontains $_ })
        if ($missing) {
            throw "这个 WSE2 版本的 $($t.Lua).dll 有 $($missing.Count) 个代理 DLL 没有转发的函数，例如 $(($missing | Select-Object -First 3) -join ', ')。按 docs/distribution.md 的「适配新的 WSE2 版本」重新生成转发表。"
        }
    }
}
# 首次安装前就存在的清单不是本脚本写的。
if (-not ($targets | Where-Object { Test-Path -LiteralPath $_.Original }) -and (Test-Path -LiteralPath $manifest)) { Remove-Item -LiteralPath $manifest }
foreach ($t in $targets) {
    if ($t.Fresh) { Move-Item -LiteralPath $t.Bridge $t.Original -Force }
    Copy-Item -LiteralPath $t.NewBridge $t.Bridge -Force
    Copy-Item -LiteralPath $t.NewEngine $GameDir -Force
}

New-Item -ItemType Directory -Force "$luaDir\msfiles" | Out-Null
Add-New "$root\config\vphys.ini" 'vphys.ini'
foreach ($file in $scripts) { Copy-Item "$root\lua\$file" $luaDir -Force }
Add-New "$root\lua\vphys_config.lua" 'vphys_config.lua'
# 操作码表由本脚本写入时随版本更新；模组自己的不动。
$operations = $optional['header_operations.py']
if (Test-Listed 'header_operations.py') {
    Copy-Item "$root\lua\msfiles\header_operations.py" $operations -Force
}
else { Add-New "$root\lua\msfiles\header_operations.py" 'header_operations.py' }
Write-Ids "$moduleDir\scene_props.txt" '^\s*(spr_\w+)\s' 'ID_scene_props.py'
Write-Ids "$moduleDir\sounds.txt" '^\s*(snd_\w+)\s' 'ID_sounds.py'
Write-Ids "$moduleDir\particle_systems.txt" '^\s*(psys_\w+)\s' 'ID_particle_systems.py'
# 动画名在 actions.txt 里不带前缀，后面跟三个整数；各段的定义行以小数开头，不匹配。
Write-Ids "$moduleDir\actions.txt" '^\s*([A-Za-z_]\w*)\s+\d+\s+\d+(\s+\d+)?\s*$' 'ID_animations.py' 'anim_'

# 载具名取自 vphys_config.lua 的 vehicles 表。
$vehicles = [regex]::Match([IO.File]::ReadAllText("$luaDir\vphys_config.lua"), '(?s)\bvehicles\s*=\s*\{(.*?)\}').Groups[1].Value
$names = @([regex]::Matches($vehicles, '(?m)(?:^|,)\s*(spr_\w+)\s*=') | ForEach-Object { $_.Groups[1].Value })
foreach ($name in Edit-PropFlags $names { param($flags) $flags -bor $moveable }) {
    [IO.File]::AppendAllText($manifest, "sokf_moveable $name`r`n")
    Write-Host "已给 $name 加上 sokf_moveable，否则玩家和马会穿过移动过的载具"
}

$main = "$luaDir\main.lua"
if (-not (Test-Path $main)) { Add-New "$root\lua\main.lua" 'main.lua' }
elseif (-not ([IO.File]::ReadAllText($main).Contains($mainLine))) { [IO.File]::AppendAllText($main, $appended) }

if ($SelfTest) {
    $config = "$luaDir\vphys_config.lua"
    [IO.File]::WriteAllText($config, [IO.File]::ReadAllText($config).Replace('selftest = false', 'selftest = true'))
}
Write-Host "已安装到 $GameDir（$(($targets | ForEach-Object { $_.Arch }) -join '、')），模组 $Module。启动后查看 $luaDir\vphys.log"
