# 参考资料

文档正文里的 `[编号]` 指向这里。每条写明它支撑了什么；没有被正文引用的列在最后的[背景阅读](#背景阅读)。引擎能力的结论全部来自实测，见[环境核实表](verification.md)，不以这里的网页为依据。

<a id="加载-dll"></a>
## 加载 DLL

1. <a id="ref-1"></a>Microsoft，[EXPORTS](https://learn.microsoft.com/en-us/cpp/build/reference/exports)，C++ 文档。导出项可以写成 `导出名=另一个模块.函数名`，代理 DLL 的转发表用的就是这种写法。
2. <a id="ref-2"></a>Microsoft，[PE Format](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)，Win32 文档，「Export Address Table」一节。转发项在导出表里存的是「DLL 名.函数名」字符串，安装脚本据此分辨代理 DLL 与原版 DLL。
3. <a id="ref-3"></a>Microsoft，[Dynamic-link library search order](https://learn.microsoft.com/en-us/windows/win32/dlls/dynamic-link-library-search-order)，Win32 文档。exe 所在文件夹排在系统文件夹之前，所以放在游戏目录里的同名 DLL 会被加载。

<a id="物理"></a>
## 物理

4. <a id="ref-4"></a>Glenn Fiedler，[Fix Your Timestep!](https://gafferongames.com/post/fix_your_timestep/)，Gaffer On Games，2004。累加器、限制单帧时间、用剩余时间插值，[设计 §3](design.md#固定步长) 的做法来自这里。
5. <a id="ref-5"></a>Erwin Coumans 等，[Bullet Physics SDK 3.25](https://github.com/bulletphysics/bullet3/releases/tag/3.25)，zlib 许可证。本工程内嵌它的刚体部分源码，[设计 §8](design.md#bullet-使用注意) 的各条由阅读这份源码得到。
6. <a id="ref-6"></a>Erwin Coumans，[Bullet 2.83 Physics SDK Manual](https://github.com/bulletphysics/bullet3/blob/master/docs/Bullet_User_Manual.pdf)，2015，「Center of mass World Transform」一节。刚体的变换总是以质心为原点；形状与质心不对齐时，用 `btCompoundShape` 平移子形状。

<a id="lua"></a>
## Lua

7. <a id="ref-7"></a>Roberto Ierusalimschy、Luiz Henrique de Figueiredo、Waldemar Celes，[Lua 5.1 Reference Manual](https://www.lua.org/manual/5.1/manual.html#5.3)，§5.3。`require` 先查 `package.loaded`，再查 `package.preload`，代理 DLL 就登记在后者。
8. <a id="ref-8"></a>LuaJIT，[ffi.* API Functions](https://luajit.org/ext_ffi_api.html)。`ffi.load` 的用法，备选调用层 `lua/vphys_ffi.lua` 使用。WSE2 禁用了它。

<a id="战团"></a>
## 战团与模组工具

9. <a id="ref-9"></a>Ruslan-700，[WSE2-Releases](https://github.com/Ruslan-700/WSE2-Releases) 与其中的 [更新日志](https://github.com/Ruslan-700/WSE2-Releases/blob/master/CHANGELOG.MD)。WSE2 的发布包、各版本的变化；发布包里的 `WSE2 SDK` 附有 Lua 说明 `luaGuide.html` 与操作码表 `header_operations_addon.py`。
10. <a id="ref-10"></a>TaleWorlds，Mount & Blade: Warband Module System 1.171，随官方模组开发包发布。操作码、触发器、prop 标志与动作标志的定义，来自其中的 `header_operations.py`、`header_triggers.py`、`header_scene_props.py`、`header_animations.py`。
11. <a id="ref-11"></a>Harry，[Tips for scene props](https://mbmodwiki.github.io/Tips_for_scene_props)，Mount&Blade Modding Wiki，2012。prop 的碰撞体以 `bo_` 开头命名，没有它的 prop 不能阻挡人和马，在编辑器里也很难选中。
12. <a id="ref-12"></a>Marco Tarini 原作、Swyter 维护，[OpenBRF Redux](https://github.com/Swyter/openbrf-redux)，GPL-2.0。查看和编辑 BRF 的常用工具。
13. <a id="ref-13"></a>zhangzhao-gg，[OpenBRF Studio](https://openbrfstudio.okethan.com/)（[源码](https://github.com/zhangzhao-gg/openbrf_studio)）。用独立的 BRF 解析器检查导出的模型、贴图和动作，并预览坐姿。BRF 各类记录的字段顺序参考了它的源码，再用原版资源包逐项核对。

<a id="车辆"></a>
## 车辆动力学

14. <a id="ref-14"></a>Transportation Research Board，[*An Assessment of the National Highway Traffic Safety Administration's Rating System for Rollover Resistance*](https://doi.org/10.17226/10308)，Special Report 265，2002，第 2 章。绊倒侧翻（tripped rollover）的定义：侧滑的车辆碰到路缘等机械障碍后翻倒。

<a id="建模"></a>
## 建模与贴图

15. <a id="ref-15"></a>Microsoft，[Programming Guide for DDS](https://learn.microsoft.com/en-us/windows/win32/direct3ddds/dx-graphics-dds-pguide)，Win32 文档。DDS 文件头的结构，导出脚本据此写贴图。
16. <a id="ref-16"></a>Microsoft，[Block Compression (Direct3D 10)](https://learn.microsoft.com/en-us/windows/win32/direct3d10/d3d10-graphics-programming-guide-resources-block-compression)，Win32 文档。BC1（即 DXT1）每个 4×4 小块存两种颜色和 16 个 2 位索引。
17. <a id="ref-17"></a>Blender，[Command Line Arguments](https://docs.blender.org/manual/en/latest/advanced/command_line/arguments.html) 与 [Empties](https://docs.blender.org/manual/en/latest/modeling/empties.html)，Blender 5.3 Manual。无界面运行脚本的参数；立方体与球体空物体，在这里用作碰撞形状的标记。

<a id="背景阅读"></a>
## 背景阅读

- 骑马与砍杀中文站，《骑马与砍杀 MOD 系统教材》中文版 v7。中文文档里「任务模板」「触发器」等用词以它为准。
- 9me，[人に見せる README をもっとリッチにしよう](https://zenn.dev/9me/articles/a56f10b524878f)，Zenn。README 的动态图和深浅色配图参考了这篇文章。
