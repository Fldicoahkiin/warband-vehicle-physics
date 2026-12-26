# 发放与维护

<a id="随模组发放"></a>
## 随模组发放

DLL 必须在游戏根目录，只订阅或只解压到 `Modules` 的模组包带不了它。用 WSE2 的模组本来就要让玩家在根目录安装 WSE2，把下面的包一起放进去即可，玩家不需要运行脚本：

```powershell
.\tools\package.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module MyMod -Out 'D:\MyMod-vphys.zip'
```

包里是根目录的文件（每种位数各 3 个 DLL，加上 `vphys.ini`）和 `Modules\MyMod\lua\`。载具的 `sokf_moveable` 由安装脚本补上时，还会带上补好的 `scene_props.txt`。`-GameDir` 里调好的配置和模组自己的 `main.lua` 会一起打包，该目录不会被改动。

| 发放方式 | 做法 |
|---|---|
| 压缩包 | 解压覆盖到游戏根目录。必须在安装 WSE2 之后 |
| 自建启动器或安装程序 | 把包里的文件连同 WSE2 一起复制到根目录，再启动 `mb_warband_wse2_x64.exe --module MyMod` |
| 创意工坊 | 工坊只写入模组目录，根目录的文件要另外提供 |

包里带着 `-GameDir` 那个版本的 Lua 原件，因此玩家的 WSE2 必须与它同版本；最稳妥的做法是把 WSE2 一起放进包里。玩家之后更新 WSE2 会覆盖代理 DLL，物理随之停用，但游戏照常运行。

<a id="发布包"></a>
## 生成发布包

给玩家和模组作者下载的包只含本工程的文件与两份许可证，不含游戏或 WSE2 的文件。解压后把游戏文件夹拖到 `install.cmd` 上即可：

```bash
git archive --format=zip --prefix=vphys/ -o build/vphys-1.0.zip HEAD LICENSE THIRD_PARTY.md install.cmd README.md README.en.md config lua tools/install.ps1 docs/design.md docs/distribution.md docs/install.md docs/development.md docs/risks.md docs/verification.md docs/milestones.md docs/evidence.md docs/assets dist/x86/lua51.dll dist/x86/vphys_x86.dll dist/x64/lua5164.dll dist/x64/vphys_x64.dll third_party/bullet3/LICENSE.txt
```

<a id="适配新的-wse2-版本"></a>
## 适配新的 WSE2 版本

更新 WSE2 后重新运行一次安装脚本即可，它会认出新的原件。没有实测过的版本会给出警告和 SHA256；`package.ps1` 默认拒绝打包这样的版本，核对来源后加 `-AllowUntested`。脚本还会比对导出表：代理 DLL 没有转发的函数，说明新版本增加了 Lua 接口，此时会停下并且不改动任何文件。用新原件重新生成转发表，再重编两种位数的代理 DLL：

```powershell
python tools\gen_forwards.py bridge\lua_forwards.h '<旧版 lua51.dll>' '<新版 lua51.dll>' '<新版 lua5164.dll>'
```

<a id="资源清理"></a>
## 资源清理

| 时机 | 动作 |
|---|---|
| 任务开始前（-19） | `vp_shutdown`：移除全部刚体、固定碰撞盒、地形，丢弃事件队列与碰撞缓存 |
| 任务开始（-20） | 重建世界，重新采样并注册。旧句柄全部失效 |
| prop 被移除 | 写回前检查，静止的载具每 0.5 s 检查一次，失效即注销 |
| 连续 3 帧脚本出错 | 停止本次任务的物理，记录日志 |
| 离开任务 | 触发器不再执行，世界保留到下一次任务开始或进程退出，最多占用一份 |

<a id="合并配置"></a>
## 合并配置

安装脚本不覆盖已有的 `vphys.ini` 和 `vphys_config.lua`。更新版本后，对照仓库里的 `config/vphys.ini` 与 `lua/vphys_config.lua` 补上缺少的内容：

| 缺少时的表现 | 补什么 |
|---|---|
| 囚车、小推车没有物理 | `vphys.ini` 的 `[vehicle.prison_cart]`、`[vehicle.handcart]`，和 `vphys_config.lua` 里 `vehicles` 的对应两行 |
| 车撞人马没有伤害 | `vphys_config.lua` 的 `agents` 一节 |
