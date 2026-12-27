# 发放与维护

<a id="随模组发放"></a>
## 随模组发放

代理 DLL 和物理引擎 DLL 必须放在游戏根目录。只解压到 `Modules` 的模组包，以及创意工坊，都带不了它们。使用 WSE2 的模组本来就要求玩家在根目录安装 WSE2，把下面的包一起放进去即可，玩家不需要运行脚本：

```powershell
.\tools\package.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module MyMod -Out 'D:\MyMod-vphys.zip'
```

包里有根目录的文件（每种位数各 3 个 DLL，加上 `vphys.ini`）和 `Modules\MyMod\lua\`。`-GameDir` 里调好的配置和模组自己的 `main.lua` 会一起打包，这个目录不会被改动。自制载具的 `.brf`、`.dds`，以及改过的 `module.ini`、`scene_props.txt`、`actions.txt` 属于模组本身，随模组一起发。

| 发放方式 | 做法 |
|---|---|
| 压缩包 | 解压覆盖到游戏根目录，必须在安装 WSE2 之后 |
| 自建的启动器或安装程序 | 把包里的文件连同 WSE2 复制到根目录，再启动 `mb_warband_wse2_x64.exe --module MyMod` |
| 创意工坊 | 工坊只写模组目录，根目录的文件要另外提供 |

包里带有 `-GameDir` 那个版本的原版 Lua DLL，所以玩家的 WSE2 必须是同一个版本。最稳妥的做法是把 WSE2 一起放进包里。玩家之后更新 WSE2 会覆盖代理 DLL，物理停用，游戏照常运行。

<a id="发布包"></a>
## 生成本工程的发布包

给玩家和模组作者下载的包只含本工程的文件与许可证，不含游戏或 WSE2 的文件：

```bash
git archive --format=zip --prefix=vphys/ -o build/vphys.zip HEAD LICENSE THIRD_PARTY.md install.cmd README.md README.en.md AGENTS.md bridge config demo dist docs examples include lua tests tools third_party/bullet3/LICENSE.txt
```

<a id="适配新的-wse2-版本"></a>
## 适配新的 WSE2 版本

更新 WSE2 后重新运行一次安装脚本。它读取新原版 DLL 的导出表[\[2\]](references.md#ref-2)并给出结果：

| 结果 | 含义与处理 |
|---|---|
| 正常装好 | 这个版本已经实测过 |
| 提示「不是实测过的 WSE2 版本」并给出 SHA256 | 接口没有变化，可以使用。核对文件来自 WSE2 的发布页，再运行[启动测试与自检](development.md#测试)。`package.ps1` 默认拒绝打包这样的版本，确认后加 `-AllowUntested` |
| 提示有代理 DLL 没有转发的函数，并停下 | 新版本增加了 Lua 接口，没有改动任何文件。按下面的方法重新生成转发表 |

转发表 `bridge/lua_forwards.h` 是已知各版本导出函数的并集。重新生成后，重编两种位数的代理 DLL：

```powershell
python tools\gen_forwards.py bridge\lua_forwards.h '<旧版 lua51.dll>' '<新版 lua51.dll>' '<新版 lua5164.dll>'
```
