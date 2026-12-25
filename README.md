# YDWE for Linux (x86_64 Complete Edition)

基于开源项目 [`actboy168/YDWE`](https://github.com/actboy168/YDWE) (v1.32.12)、[`sumneko/w3x2lni`](https://github.com/sumneko/w3x2lni) (v2.7.3)、[`shuen4/jasshelper`](https://github.com/shuen4/jasshelper) (0.A.9.1) 与 [`lep/pjass`](https://github.com/lep/pjass) 构建的 **100% 完整目录对标 Linux x86_64 原生版 YDWE**（原生联动开源 Linux 运行时套件 [`Warcraft3-Linux`](https://github.com/linqi88/Warcraft3-Linux)）。

本仓库完整保留了 Windows 版 YDWE 的**全部目录结构、全部 53 个核心 Lua 运行时脚本、全部 242 个 UI/JAPI/YDTrigger 触发器定义与扩展库、全部 253 个中英文 MPQ 数据与界面皮肤文件、全部 59 张官方演示地图（`.w3x`/`.w3m`，共 66 个文件）及全部 38 个 `YDWE.sln` 上游工程源码**，并通过了针对真实 **Warcraft III 1.27a (`1.27.0.52240`) 全量 436 张地图语料库**（`157` 张客户端磁盘地图 + `220` 张四层 MPQ 战役/补丁内嵌地图 + `59` 张 YDWE 官方演示地图）与 **230 张真实 MPQ BLP1 贴图**的 100% 零遗漏回归测试与 Wine 11.23 New WoW64 + Xvfb 实机拉起验证。

## 全量实机与语料库验证成绩单（Warcraft III 1.27a Full-Corpus Verified）

| 测试维度 | 覆盖规模 | 结果 | 关键验证细节 |
| :--- | :--- | :--- | :--- |
| 客户端磁盘地图全集 | **157 / 157 张** (`43` `.w3m` + `114` `.w3x`) | **100% 通过** | 覆盖全部 RoC / TFT 对战与特殊符号文件名地图：`maphash` (v20/v24)、`mapdump`、`wtg-check`、5 阶段 `compile` 零失败 |
| 四层 MPQ 战役与补丁地图全集 | **220 / 220 张** (`war3` / `War3x` / `War3xLocal` / `War3Patch` + `DemoCampaign.w3n`) | **100% 通过** | 完整支持 2002 RoC `WTG! v4` 与 TFT `WTG! v7` 非 0/1 Win32 `BOOL` 注释触发器；针对 2002 原版 `Human06.w3m` 历史 `return false` 笔误提供 `--lax-pjass` 兼容选项 |
| YDWE 官方演示地图全集 | **59 / 59 张** | **100% 通过** | 支持多进程并发隔离编译、Lua 编译期 `require 'slk'` 动态造物、`<? import(...) ?>` 注入与 JAPI `objecttype -> Null` 触发器解析 |
| `w3x2lni` (`w2l`) 全模式往返 | **76 / 76 项** (`22` 单元测试 + `11` 类代表地图 `lni -> obj -> slk`) | **100% 通过** | 含裸相对目录输出、撇号/括号/中文路径、战役触发器无损往返及重编译校验 |
| 真实 MPQ BLP1 贴图与 5 层级联读取 | **230 / 230 张** BLP1 + 5 层 MPQ 优先级链 | **100% 通过** | 覆盖 JPEG-BLP1 (无 Alpha / 8-bit Alpha)、调色板 BLP1 (0/1/4/8-bit Alpha) 与非正方形贴图的 `BLP1 <-> PNG/BMP/JPG` 双向转换 |
| Wine 11.23 New WoW64 + Xvfb 实机拉起 | **4 类地图连续实机运行** (`War3.exe` `1.27.0.52240`) | **100% 通过** | 纯 64 位 Linux 系统调用绕过容器 32 位 `socketcall` `seccomp` 拦截；实机 OpenGL 渲染并执行 YDWE 编译的 SLK 单位与 JASS VM `PreloadGenEnd` 落盘证明 |

## 核心能力与工程增强一览

- **完整 5 阶段多进程安全原生地图编译管线 (`./ydwe compile`)**：
  1. `inject_code.lua`：扫描 `ui/{ydwe,japi}/jass/*.cfg`（102 项配置），按严格 JASS 标识符词边界幂等注入 `YDWEBase.j`、`YDWETimerSystem.j`、反泄漏 BJ 等函数库，并在进程级独立临时目录内隔离生成 `YDTrigger/Import.h`（支持多进程高并发并行编译零竞态）。
  2. `ydwe-wave`（原生 C++17 + `Boost.Wave`）：兼容 `Wave.exe` 全部参数、空格分隔 `-I <dir>` / `-S <dir>` / `-D <macro>`、C99 变参宏、`WaveForce.i` 与跨平台 `#include` 路径归一化。
  3. `template.lua` + `slk.lua` + `computed/import.lua`：原生执行 `<? local slk = require 'slk' ... ?>` 动态物编创建与 `<? import('path')(buf) ?>` 编译期外部脚本/资源导入，全新 MPQ 重打包机制确保全部动态生成的物编与导入文件 100% 写入目标地图。
  4. `clijasshelper`（原生 64 位 FreePascal + `cmem` `mremap` 分配器 + $O(1)$ `SourceFeeder`）：完整支持 vJass / Zinc 结构体、库依赖拓扑排序与函数内联优化；修复了 FreePascal `TStringStream.DataString` 与默认堆分配器在 32,000+ 行超大地图（如 `OrcX01.w3x` 1.58 MB JASS）上的 $O(N^2)$ 拷贝瓶颈，超大地图编译提速 **3.76 倍**。
  5. `pjass` + `w3x2lni`：默认开启严格语法与类型检查，自动识别 War3 **1.20e Return Bug (`+rb`)**，并新增 `--lax-pjass`（透传 `+nosemanticerror` 以兼容暴雪 2002 原版战役历史脚本）与 `--no-pjass` 选项；完整保留 512 字节 `HM3W` 地图头，支持 `.w3x`/`.w3m`、LNI 目录、`W2L\x01` 标记 `.w3x` 输入及 `--format obj|slk|lni` 输出。
- **原生 YDWE 触发器 UI 表编译 (`./ydwe ui-build`)**：支持 `--lang zh-CN` 与 `--lang en-US` 真正编译对应语种的 `UI/TriggerData.txt`、`UI/TriggerStrings.txt`、`UI/WorldEditStrings.txt`、`UI/WorldEditData.txt` 与单位词条表。
- **TESH 全量 JASS/BJ/YDWE/JAPI 符号检索 (`./ydwe tesh`)**：联合检索 `plugin/tesh/funclist.db`（2,088 个标准函数 + 730 个常量）与 `ui/`、`compiler/include/`、`share/mpq/` 下全部扩展 JAPI/YDWE `.j` 头文件签名，支持 `--exact`、`--limit` 与 `--json`。
- **双模式二进制 `.wtg` 触发器校验与未知 UI 推导 (`./ydwe wtg-check`)**：同时支持混乱之治 **RoC `WTG! v4`** 与冰封王座 **TFT `WTG! v7`**（含暴雪战役非 0/1 Win32 `BOOL` 注释触发器与 JAPI `objecttype -> Null` 参数类型推导）。
- **Wine 11.23 New WoW64 + Xvfb 一键配置与无头实机测试 (`scripts/setup-wine-war3.sh` & `./ydwe test-map`)**：支持常规多架构 Wine32 与免 `:i386` 便携版 Wine 11.23 New WoW64，自动注入 `Allow Local Files = 1`、`seenintromovie = 1`、`CP936 / LCID 0804` 中文区域注册表与中文字体软链，并在 `--timeout` 到期时自动回收后台 `wineserver` 守护进程，确保 CI/CD 管道零挂起。

## 快速开始

### 1. 安装编译与运行依赖（Ubuntu 22.04+ / Debian 12+）

```bash
sudo apt-get update
sudo apt-get install -y \
  build-essential bison flex fp-compiler fp-units-fcl fp-units-base \
  libboost-wave-dev libboost-filesystem-dev libboost-thread-dev libboost-system-dev \
  liblua5.4-dev lua5.4 libstorm-dev libstorm9 \
  libjpeg-dev libpng-dev zlib1g-dev python3
```

### 2. 一键源码重编译与 18 项全链路自检

```bash
make build   # 从源码编译全部 10 组 Linux x86_64 原生可执行程序与 .so 动态库
make test    # 运行全部 18 大项自动化验收测试（含 4 进程并发编译全部 59 张官方演示地图与 22 项 w3x2lni 单元测试）
```

### 3. 命令行工具使用示例

```bash
# 查看 YDWE 与各原生编译器版本及挂载状态
./ydwe version

# 编译 .w3x/.w3m 地图、LNI 目录或 W2L 标记 .w3x（支持 obj/slk/lni 输出及全部高级开关）
./ydwe compile input_map.w3x -o output_map.w3x
./ydwe compile ./my_lni_map_dir --slk -o output_slk.w3x
./ydwe compile ./my_lni_map_dir/.w3x --format lni -o ./compiled_lni_dir
./ydwe compile legacy_roc_campaign.w3m -o fixed.w3m --lax-pjass

# 检索 TESH + JAPI 函数与常量签名（支持 --exact、--limit 与 --json）
./ydwe tesh EXGetUnitAbility --json
./ydwe tesh CreateUnit --exact --json

# 中文触发器名转 YDTrigger JASS 标识符（默认 Base62 或 --pinyin 拼音模式）
./ydwe trigname "初始化英雄技能"
./ydwe trigname "初始化英雄技能" --pinyin

# 使用内置 w3x2lni 拆包/打包/优化地图（lni / obj / slk / template / test）
./ydwe w2l lni input_map.w3x ./unpacked_lni_dir
./ydwe w2l obj ./unpacked_lni_dir repacked_map.w3x
./ydwe w2l slk input_map.w3x optimized_map.w3x
./ydwe w2l test

# 编译生成标准 WorldEdit 触发器定义表（支持 zh-CN 与 en-US）
./ydwe ui-build -o ./built_ui_zh --lang zh-CN
./ydwe ui-build -o ./built_ui_en --lang en-US

# 校验二进制触发器文件 war3map.wtg（兼容 RoC v4 与 TFT v7）并可选导出未知 UI
./ydwe wtg-check input_map.w3x --fix-out ./unknownui

# 绑定真实魔兽客户端后读取 5 层级联 MPQ 资源 (virtual_mpq > War3Patch > War3xLocal > War3x > war3)
./ydwe config set Linux.Warcraft3Path=/path/to/Warcraft3
./ydwe mpq-read --mounts
./ydwe mpq-read --war3-only "Scripts/common.j" -o common_127.j

# BLP1 与 PNG / BMP / JPEG 纹理互转
./ydwe blpconv icon.blp icon.png
./ydwe blpconv icon.png icon_repacked.blp --quality 90

# 计算魔兽房间地图哈希 (CRC32 / ROLC / SHA-1) 与生成 ydhost map.cfg
./ydwe maphash input_map.w3x --version 24
./ydwe mapdump input_map.w3x -o map.cfg

# 方式 A（常规桌面/服务器 Linux）：一键安装多架构 Wine + Mesa OpenGL/EGL + Xvfb 并完成注册表注入与客户端绑定
./scripts/setup-wine-war3.sh --install-deps --war3-path "/path/to/Warcraft III Frozen Throne"

# 方式 B（Docker/K8s 云容器或纯 64 位无 i386 环境）：一键部署便携版 Wine 11.23 New WoW64（100% 纯 64 位系统调用，绕过容器 32 位 socket seccomp 限制）
./scripts/setup-wine-war3.sh --install-wow64 --install-deps --war3-path "/path/to/Warcraft III Frozen Throne"

# 通过 Wine / Xvfb 实机拉起测试地图（支持 --xvfb、--opengl/-d3d、--window/-fullscreen、--timeout 及 Windows -war3 -loadfile 参数）
./ydwe test-map output_map.w3x --xvfb --opengl --window --timeout 15
./ydwe -war3 -loadfile output_map.w3x
```

### 4. 与 `Warcraft3-Linux` 联动绑定

本仓库与开源 Linux 运行时启动器 [`linqi88/Warcraft3-Linux`](https://github.com/linqi88/Warcraft3-Linux) 原生配套。在已部署 `Warcraft3-Linux` 的环境上，可一键将客户端路径与 Wine 11.23 New WoW64 运行时配置同步写入本地 `EverConfig.cfg`：

```bash
/path/to/Warcraft3-Linux/war3-linux bind-ydwe "$(pwd)"
./ydwe test-map output_map.w3x --xvfb --opengl --window --timeout 15
```

## Windows 版 vs. Linux 版模块完整度对标表

| 模块分类 | 组件名称 | 仓库路径 | Linux 状态 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| 启动与配置 | `ydwe` / `ydweconfig` / `bin/lua` | `./ydwe`, `Development/Component/bin/` | **原生 ELF64 激活** | 统一 CLI 启动器、`-war3/-loadfile` 兼容、`EverConfig.cfg` 管理与专用 Lua 5.4 解释器 |
| 编译工具链 | `ydwe-wave` / `clijasshelper` / `pjass` | `Development/Component/compiler/` | **原生 ELF64 激活** | Wave 预处理、`cmem` 加速 64 位 vJass/Zinc 编译、PJass 1.20(`+rb`)/1.24/`--lax-pjass` 校验 |
| 编译期库 | `compiler/include` + `jass/{20,24}` + `script` | `Development/Component/compiler/` | **100% 完整激活** | 进程级并发隔离 `YDTrigger/Import.h`、旧版 `YDTrigger*` 宏兼容、`<? import ?>` 回写 |
| 物编与转换 | `w3x2lni` + `w2l` + 4 个 Lua C 模块 | `Development/Component/plugin/w3x2lni/` | **原生 ELF64 + `.so` 激活** | 含中英文完整数据表、RoC/TFT WTG v4/v7 与 `W2L\x01` 标记识别，22/22 单元测试全绿 |
| 核心 C++ 库 | `ydwe_native` / `BlpConv` / `maphash` / `SlkLib` / `minizip` | `Development/Component/bin/` | **原生 ELF64 + `.so` 激活** | MPQ (`HM3W`)、BLP1/BMP/PNG/JPG 图像转换、房间哈希、SLK 库、拼音/GBK/触发器标识符、ZIP |
| Lua 运行时 | `script/{common,ydwe,war3}` (53 文件) | `Development/Component/script/` | **100% 保留并激活** | `uiloader`、`ui-builder`、`wtg_checker`、`i18n`、`log`、`event`、`virtual_mpq` 原生运行 |
| UI 与资源 | `ui/` (242) + `share/` (253) + `example(演示地图)` (59 图/66 文件) | `Development/Component/` | **100% 完整保留并验证** | 全部触发器 UI、102 项 JASS 扩展库、皮肤、词条与 **436/436 张全量地图语料 100% 通过** |
| WE 图形扩展 | `YDTrigger` / `Tesh` / `YDColorizer` / `YDClient` / `YDTaskbarSupport` | `Development/Plugin/WE/`, `Component/plugin/` | **源码+资产保留 + CLI 能力激活** | `funclist.db` + JAPI 头文件 (`./ydwe tesh`)、`ConvertTriggerName` (`./ydwe trigname`) 原生生效 |
| 魔兽运行时扩展 | `yd_loader` / `yd_jass_api` / `yd_lua_engine` / `yd_jass_debug` / `yd_d3d8hook` / `yd_mutil_warcraft3` / `yd_virtual_mpq` | `Development/Plugin/Warcraft3/`, `Component/plugin/warcraft3/` | **源码+配置保留 + Wine 11.23 实机验证** | 支持 Wine 11.23 New WoW64 + Xvfb 无头实机拉起 `War3.exe` 1.27a 运行 YDWE 编译地图 |

## 开源许可

本项目遵循上游 [`actboy168/YDWE`](https://github.com/actboy168/YDWE) 的 **GNU General Public License v3.0 (GPL-3.0)** 协议发布，各子模块许可证详见 [`LICENSE`](./LICENSE) 与 [`THIRD_PARTY_LICENSES.md`](./THIRD_PARTY_LICENSES.md)。
