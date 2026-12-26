# 演示视频

视频由两部分合成：游戏录像，和录制时逐帧写下的物理状态。叠加的碰撞体、速度、冲量和曲线都来自后者，与画面是同一次运行。

```
recorder/          在 Windows 上录制
  record.ps1       运行一组镜头，同时录屏、录音，得到 .mp4、.wav、.film
  film.lua         游戏内录制器：摆放、运镜、逐帧写 film.txt
  shots/*.lua      镜头脚本：field 平地撞击、ram 冲撞、town 城镇、freeze 远处冻结、horse 骑马、battle 战场
  loopback.c       录系统混音的小程序
render/            在任意系统上合成
  shots.py         剪辑清单：每个事件的正常速度片段、慢放片段、说明文字
  film.py          解析 .film，插值位置和朝向，把世界坐标投影到画面
  overlay.py       慢放时的场景标注与右侧数据栏
  cards.py         片头的原理说明与片尾
  draw.py          绘图基元
  render.py        入口
```

## 录制

先把 `loopback.c` 编译成 `loopback.exe`，并让 `ffmpeg` 在 PATH 里：

```powershell
.\demo\recorder\record.ps1 -GameDir 'D:\Games\MountBlade Warband' -Shots field -Seconds 260 -Out D:\footage
```

录像与 `.film` 的时间差一个常数，写在 `render/shots.py` 的 `OFFSET`。换了录像要重新对齐：挑一帧撞击，调到碰撞框与车身重合为止。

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
