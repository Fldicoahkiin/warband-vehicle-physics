# 演示视频

视频由两部分合成：游戏录像，和录制时逐帧写下的物理状态。叠加的碰撞形状、速度、冲量和曲线都来自后者，与画面是同一次运行。

```
recorder/          在 Windows 上录制
  record.ps1       运行一组镜头，同时录屏、录音，得到 .mp4、.wav、.film
  film.lua         游戏内录制器：摆放、运镜、逐帧写 film.txt
  shots/*.lua      镜头脚本：field 平地撞击、ram 冲撞、town 城镇、freeze 远处冻结、horse 骑马、battle 战场、models 自制载具
  loopback.c       录系统混音的小程序
render/            在任意系统上合成
  shots.py         剪辑清单：每个事件的正常速度片段、慢放片段、说明文字
  film.py          解析 .film，插值位置和朝向，把世界坐标投影到画面
  overlay.py       慢放时的场景标注与右侧数据栏
  cards.py         原理说明、制作载具的步骤、片尾三张卡片
  draw.py          绘图基元
  render.py        入口
  readme_art.py    README 顶部的动画与流程图
```

## 录制

先在 Visual Studio 的开发者命令行里编译录音程序，放在 `demo\recorder\` 里；没有它就不录声音。还要让 `ffmpeg` 在 PATH 里：

```powershell
cd demo\recorder; cl /nologo /utf-8 /O2 loopback.c ole32.lib
```

```powershell
.\demo\recorder\record.ps1 -GameDir 'D:\Games\MountBlade Warband' -Shots field -Seconds 260 -Out D:\footage
```

| 参数 | 用途 |
|---|---|
| `-Scene` | 野战镜头的场景编号，默认是原版的平原。时刻固定在 13 点，并关掉高草、压平地势，便于看清车 |
| `-Region` | 录屏的范围：宽、高、左、上。叠加层按 1920×1080、不缩放的画面计算投影，屏幕更大时取游戏窗口正中的一块 |
| `-Module` | 镜头 `models` 需要装好示例载具的模组，先运行 [`tools\add_vehicles.ps1`](../docs/custom-vehicles.md#先跑通示例) |

录屏用 ffmpeg 的 `gdigrab`。

录像与 `.film` 的时间差一个常数，写在 `render/shots.py` 的 `OFFSET`。换了录像要重新对齐：`.film` 里每次换镜头有一行 `B|时间|名称`，让它们与录像里画面切换的时刻对上，再看碰撞形状是否与车身重合。

## 合成

需要 `ffmpeg`，以及 Python 3.10 以上的 `numpy`、`skia-python`。字体用苹方与 Menlo，其他系统在 `render/draw.py` 里换成本机有的字体。

```bash
python3 demo/render/render.py stills <素材目录> <输出目录>
```
```bash
python3 demo/render/render.py video <素材目录> demo.mp4
```

`stills` 每个片段出一张静帧，用来检查排版。`video` 把片段放在与输出同名的文件夹里，中断后可以接着跑；改了剪辑清单或画法后，先删掉受影响的片段。章节时间写进其中的 `chapters.txt`。

原始录像约 700 MB，不在仓库里。
