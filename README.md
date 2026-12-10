<div align="center">

<img src="docs/images/app-icon.png" width="96" alt="Roon HarmonyOS" />

# Roon HarmonyOS

**把 Roon 带进鸿蒙：手机遥控、本机播放、车机大屏与全屏歌词。**

[![HarmonyOS NEXT](https://img.shields.io/badge/HarmonyOS%20NEXT-API%2013-0A59F7?style=flat-square)](https://developer.huawei.com/consumer/cn/harmonyos/)
[![ArkTS](https://img.shields.io/badge/UI-ArkTS-3178C6?style=flat-square)](https://developer.huawei.com/consumer/cn/arkts/)
[![C++](https://img.shields.io/badge/Audio-C%2B%2B%20NDK-00599C?style=flat-square)](https://developer.huawei.com/consumer/cn/)
[![Go](https://img.shields.io/badge/Gateway-Go%201.21-00ADD8?style=flat-square&logo=go&logoColor=white)](https://go.dev/)
[![Platform](https://img.shields.io/badge/Device-Phone%20%7C%20Tablet%20%7C%20Car-4CC38A?style=flat-square)](#车机模式)

原生 ArkUI · C++ NDK 音频引擎 · Go 家侧伴侣网关 · 自动 LAN/WAN 路由

</div>

<p align="center">
  <img src="docs/images/car-now-playing.jpg" width="100%" alt="车机模式：正在播放" />
</p>

<p align="center"><sub>车机模式 · 沉浸式播放页：大封面、大按钮、实时歌词预览与音量控制（HarmonyOS 车机模拟器 3402×1620）</sub></p>

---

## 为什么做这个项目

Roon 拥有出色的曲库管理和多房间播放能力，但移动端一直缺少鸿蒙原生体验。**Roon HarmonyOS** 用 ArkUI 重写了遥控与播放界面，并额外做了一个**家侧伴侣网关**，把 Roon Core 的 MOO/1 协议、封面图片、音频流和歌词能力安全地带到公网与车机。

- **手机就是遥控器**：浏览、搜索、队列、Zone 切换、音量与传输控制。
- **手机也是播放器**：接入鸿蒙 `OHAudio` 与 `AVSession`，支持 Opus / FLAC / PCM 本机播放与后台保活。
- **车机是独立大屏体验**：横屏专属排版，左侧导航、大封面、大按钮，歌单与歌手直达播放。
- **全屏封面 + 同步歌词**：逐行高亮，跟随播放进度滚动，停车等人时也赏心悦目。
- **在家直连，出门公网**：家庭 Wi-Fi 自动走 LAN，离开后切 WAN，回到家自动切回 LAN。

> 非官方客户端。Roon 是 Roon Labs LLC 的商标，本项目与 Roon Labs 无隶属关系。

## 功能一览

| 模块 | 能力 |
| --- | --- |
| 遥控 | 资料库 / 专辑 / 艺术家 / 曲目 / 类型 / 歌单 / 电台、搜索、队列、Zone 与音量 |
| 本机播放 | OHAudio 输出、Opus / FLAC / PCM、AVSession 媒体会话、后台音频任务 |
| 车机 | 横屏独立布局、左侧导航、歌单与歌手书架、队列、驾驶级大按钮 |
| 歌词 | 全屏封面 + LRC 同步歌词、逐行高亮、LRCLIB 自动匹配、缓存 |
| 网络 | LAN / WAN / 自动路由、Bearer Token、家庭 SSID 识别、断线退避重连 |
| 界面 | Roon 取色（`#7575F3`）、Lato 字体、波形进度条、中英双语 |

## 截图预览

### 车机模式

<p align="center">
  <img src="docs/images/car-fullscreen-lyrics.jpg" width="100%" alt="全屏封面与同步歌词" />
</p>

<p align="center"><sub>全屏封面 + 同步歌词：当前行高亮，背景使用封面模糊铺底</sub></p>

<table>
  <tr>
    <td width="50%"><img src="docs/images/car-playlists.jpg" width="100%" alt="车机歌单" /><br /><sub>歌单书架 · 点播放立即开始，点封面查看曲目</sub></td>
    <td width="50%"><img src="docs/images/car-playlist-tracks.jpg" width="100%" alt="歌单曲目" /><br /><sub>歌单曲目 · 首行 Play Playlist，曲目点开即播</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/car-artists.jpg" width="100%" alt="车机歌手" /><br /><sub>歌手书架 · 按字母排列，点入查看专辑与 Play Artist</sub></td>
    <td width="50%"><img src="docs/images/car-queue.jpg" width="100%" alt="车机队列" /><br /><sub>实时队列 · 当前曲目高亮，点任意曲目从此播放</sub></td>
  </tr>
</table>

### 手机 / 平板

<table>
  <tr>
    <td width="25%"><img src="docs/images/phone-home.jpg" width="100%" alt="首页" /><br /><sub>首页</sub></td>
    <td width="25%"><img src="docs/images/phone-library.jpg" width="100%" alt="资料库" /><br /><sub>资料库</sub></td>
    <td width="25%"><img src="docs/images/phone-now-playing.jpg" width="100%" alt="正在播放" /><br /><sub>正在播放</sub></td>
    <td width="25%"><img src="docs/images/phone-search.jpg" width="100%" alt="搜索" /><br /><sub>搜索</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/images/phone-gateway.jpg" width="360" alt="网关配置" />
</p>

<p align="center"><sub>网关配置：LAN / WAN 地址、Bearer Token、家庭 Wi-Fi 与自动路由</sub></p>

## 架构

```mermaid
flowchart LR
  subgraph HarmonyOS["HarmonyOS 客户端"]
    UI["ArkUI · ArkTS<br/>手机 / 平板 / 车机"]
    NDK["C++ NDK<br/>OHAudio · AVSession"]
  end

  subgraph Home["家侧伴侣网关（Go）"]
    API["HTTP / WebSocket<br/>Bearer Token"]
    IMG["封面代理 + 缓存"]
    LRC["歌词匹配 + 缓存"]
    AUDIO["Slimproto / Pipe<br/>Opus · FLAC · PCM"]
  end

  CORE["Roon Core<br/>MOO/1"]

  UI <-->|"MOO/1 over WS / WSS"| API
  UI -->|"封面 HTTP"| IMG
  UI -->|"歌词 HTTP"| LRC
  IMG --> CORE
  LRC -->|"查询 LRC"| LRCLIB["lrclib.net"]
  API <--> CORE
  AUDIO <--> CORE
  NDK <-->|"音频流"| AUDIO
```

- 客户端只依赖网关的 **HTTP + WebSocket**，公网部署时用 Caddy 自动签发 HTTPS / WSS。
- 网关把 Roon MOO/1 请求代理给 Core，同时负责封面缓存、歌词匹配和可选的音频流转码。
- 车机与手机共用同一套 Roon 数据与网关，但使用两套完全不同的排版。

## 快速开始

### 0. 前置条件

- Roon Core 1.8+（已在一台常开的机器上运行）
- HarmonyOS NEXT 设备或模拟器，API 13+
- DevEco Studio 5.0.1+（含 OpenHarmony SDK / NDK）
- Go 1.21+（仅网关需要）
- ffmpeg（需要本机播放 / 转码时安装）

### 1. 启动家侧网关

```bash
cd gateway
make build

ROON_CORE_HOST=192.168.1.20 \
ROON_OHOS_TOKEN=change-me-to-a-long-secret \
ROON_AUDIO_SOURCE=slimproto \
./bin/roon-ohos-gateway
```

不设置 `ROON_CORE_HOST` 时会通过 SOOD 自动发现局域网内的 Roon Core。验证服务：

```bash
curl http://127.0.0.1:9400/healthz
# {"stats":{...},"status":"ok"}
```

Docker 部署（主机网络，便于 SOOD 发现与音频端口）：

```bash
cd gateway/deploy
docker compose up -d --build
```

公网访问示例（Caddy 自动 HTTPS / WSS）：

```bash
cd gateway/deploy
caddy run --config Caddyfile
```

### 2. 构建鸿蒙客户端

```bash
cd harmony-client
ohpm install --all
hvigorw assembleHap --mode module -p product=default --no-daemon

# 模拟器可直接安装未签名 HAP；真机请在 DevEco Studio 配置自动签名
hdc install -r entry/build/default/outputs/default/entry-default-unsigned.hap
```

### 3. 首次连接

1. 打开 App，点右上角 **URL**，或进入 **设置 → 服务器与路由 → 服务器设置**。
2. 填写：
   - **LAN URL**：`http://<网关局域网 IP>:9400`
   - **Bearer Token**：网关启动时使用的 `ROON_OHOS_TOKEN`
   - **家庭 Wi-Fi SSID**（可选）：用于自动判断“到家”/“离家”
3. 点 **Save & Connect**。
4. 首次连接时，Roon 会把它识别为扩展 **Roon Harmony Native**：打开 Roon → *Settings → Extensions*，启用一次即可。授权 token 会被保存，后续自动复用。
5. 顶部出现绿色的 `LAN · OPUS` / `WAN · OPUS` 即表示连接成功。

> 只想用手机遥控、不在手机本机播放？把网关的 `ROON_AUDIO_SOURCE` 设为 `none`，网关仍会提供遥控、封面与歌词能力。

## 使用说明

### 手机 / 平板

- 底部四个页签：**首页 / 资料库 / 搜索 / 设置**。
- 首页展示最近添加的专辑、资料库快捷入口和迷你播放条。
- 资料库支持 **专辑 / 艺术家 / 曲目 / 类型 / 播放列表 / 电台**，可切换排序。
- 播放页支持波形拖动 seek、队列弹出、输出设备切换、音量控制。
- 可在设置中切换 **中文 / English**，切换会立即生效并持久化。

### 车机模式

车机界面不是把手机页面拉宽，而是独立设计的一套横屏布局：

- **左侧导航栏**：正在播放 / 歌单 / 歌手 / 队列，始终可见。
- **正在播放**：大封面、大标题、波形式进度、超大传输按钮、音量滑杆、实时歌词预览。
- **歌单**：封面书架，点 **▶** 立即从歌单开始播放，点封面进入曲目列表；曲目列表首行是 Roon 的 **Play Playlist**。
- **歌手**：字母索引书架，进入后可看到 **Play Artist** 与专辑 / 曲目。
- **全屏舞台**：点封面或“全屏封面 / 歌词”进入，封面 + 模糊背景 + 逐行高亮歌词；点右上角退出。
- **输入方式**：除了触摸，也支持方向键 / 旋钮的焦点导航（Tab 切换焦点，Enter 确认），方便车机实体按键。

进入方式：

- 车机设备，或宽 ≥ 900vp、高 ≤ 760vp 的横屏屏幕启动时**自动进入**；
- HiCar 报告 `RUNNING` 时自动进入（需要真机 CarKit 权限）；
- 非车机设备仅在符合上述横屏比例时显示手动入口，手机竖屏不会出现驾驶布局。

### 歌词

歌词不由 Roon Core 提供，而是由网关按“曲名 + 艺术家 + 专辑 + 时长”向 [LRCLIB](https://lrclib.net/) 匹配：

```http
GET /ohos/lyrics?title=...&artist=...&album=...&duration=...
Authorization: Bearer <token>
```

- 优先返回带时间轴的 LRC，逐行高亮；只有纯文本时显示静态歌词。
- 成功与“未找到”都会缓存 24 小时，避免重复请求。
- 匹配不到时界面显示“暂无歌词”，不影响播放。
- 网关需要能访问公网；纯内网部署时歌词会降级为不可用。

## 网关配置

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `ROON_OHOS_LISTEN` | `:9400` | 网关监听地址 |
| `ROON_OHOS_TOKEN` | 自动生成并持久化 | 客户端 Bearer Token，生产环境务必固定为强随机值 |
| `ROON_CORE_HOST` | 空（SOOD 发现） | Roon Core 的 IP / 主机名 |
| `ROON_HTTP_PORT` | `9100` | Roon Core 的 MOO / HTTP 端口 |
| `ROON_SLIM_PORT` | `3483` | Slimproto 端口，本机播放时使用 |
| `ROON_AUDIO_SOURCE` | `slimproto` | `slimproto` / `pipe` / `none` |
| `ROON_PLAYER_NAME` | `HarmonyOS Gateway` | 在 Roon 中显示的播放器名称 |
| `ROON_DEFAULT_CODEC` | `opus` | `opus` / `flac` / `pcm` |
| `ROON_OPUS_BITRATE` | `256000` | Opus 码率（16k–510k） |
| `ROON_FFMPEG_BIN` | `ffmpeg` | ffmpeg 可执行文件路径 |
| `ROON_DATA_DIR` | `./data` | 封面缓存、token 等数据目录 |

客户端配置项：

| 配置 | 说明 |
| --- | --- |
| LAN URL | 家庭网络中的网关地址，例如 `http://192.168.1.20:9400` |
| WAN URL | 公网地址，例如 `https://roon.example.com` |
| Bearer Token | 与网关一致的访问令牌 |
| Home Wi-Fi SSIDs | 命中这些 SSID 时优先走 LAN |
| 路由模式 | `AUTO`（推荐）/ `LAN ONLY` / `WAN ONLY` |
| 音频编码 | `OPUS` / `FLAC` / `PCM` |
| 本机播放 | 是否把音频流拉到当前鸿蒙设备播放 |
| Roon Core 直连 | 高级选项：绕过网关直连 Core（SOOD） |

## 项目结构

```text
roon-harmonyos/
├── harmony-client/                    # HarmonyOS Stage 模型工程（API 13+）
│   └── entry/src/
│       ├── main/ets/
│       │   ├── pages/Index.ets        # 页面编排、连接与播放状态
│       │   ├── components/            # 手机页面、车机界面、队列、波形等
│       │   ├── network/               # SOOD / MOO / 网关 / 歌词客户端
│       │   ├── media/                 # OHAudio 桥接、AVSession、后台任务、HiCar
│       │   └── model/                 # 类型、主题、国际化、歌词解析
│       ├── main/cpp/                  # C++17 NDK：分帧、环形缓冲、OHAudio、NAPI
│       ├── test/                      # @ohos/hypium 单元测试
│       └── ohosTest/                  # 设备侧集成测试
├── gateway/                           # Go 家侧伴侣网关
│   ├── cmd/gateway/                   # 入口
│   ├── internal/                      # config / sood / moo / slimproto / audio / server
│   ├── deploy/                        # Dockerfile / docker-compose / Caddyfile
│   └── Makefile                       # build / test / run
└── docs/                              # 鸿蒙客户端设计文档
    └── images/                        # README 预览图
```

## 开发与测试

网关：

```bash
cd gateway
make test     # go test -race，含竞态检查
make build
```

客户端单元测试与构建：

```bash
cd harmony-client
hvigorw test --no-daemon
hvigorw assembleHap --mode module -p product=default
```

C++ 音频内核主机侧回归（ASan / UBSan）：

```bash
clang++ -std=c++17 -Wall -Wextra -Werror -fsanitize=address,undefined -g -O1 \
  -I harmony-client/entry/src/main/cpp \
  harmony-client/entry/src/main/cpp/ring_buffer.cpp \
  harmony-client/entry/src/main/cpp/frame_protocol.cpp \
  harmony-client/entry/src/main/cpp/oh_audio_engine.cpp \
  harmony-client/entry/src/main/cpp/tests/test_audio_core.cpp \
  -o /tmp/test_audio_core && /tmp/test_audio_core
```

设备侧集成测试：

```bash
hdc install -r entry/build/default/outputs/ohosTest/entry-ohosTest-unsigned.hap \
  entry/build/default/outputs/default/entry-default-unsigned.hap
hdc shell "aa test -b com.longshot.roonharmony -m entry_test \
  -s unittest OpenHarmonyTestRunner -s timeout 120000"
```

## 常见问题

<details>
<summary><b>第一次连接后一直提示需要授权？</b></summary>

打开 Roon → *Settings → Extensions*，找到 **Roon Harmony Native** 并启用。授权只需一次；如果更换了 Roon Core 或清空了 App 数据，需要重新授权。
</details>

<details>
<summary><b>网关健康检查正常，但 App 连不上？</b></summary>

- 确认 LAN URL 使用网关所在机器的**局域网 IP**，而不是 `127.0.0.1`。
- 确认 Bearer Token 完全一致（可在网关启动日志或 `data/gateway-token` 中查看）。
- 若客户端与网关不在同一网段，请配置 WAN URL，或把路由模式临时切到 `WAN ONLY`。
</details>

<details>
<summary><b>为什么部分歌曲没有歌词？</b></summary>

歌词来自 LRCLIB 的公开曲库，冷门曲目、现场版、纯音乐可能没有匹配结果。界面会显示“暂无歌词”，播放不受影响。
</details>

<details>
<summary><b>车机模式没有自动出现？</b></summary>

- 确认是车机设备，或横屏且宽 ≥ 900vp、高 ≤ 760vp（典型车机为 1260×600vp）；
- 真机 HiCar 需要 `ACCESS_CAR_DISTRIBUTED_ENGINE` 权限；
- 手机竖屏不会显示车机入口，避免把驾驶布局挤进手机。
</details>

## Roadmap

- [ ] 歌手封面与歌单封面的自动补全（当前使用首字母渐变占位）
- [ ] 车机端搜索与语音入口
- [ ] 歌词手动偏移与本地歌词文件回退
- [ ] 更多 HarmonyOS 设备形态（折叠屏 / 智慧屏）适配

## 致谢

- [Roon](https://roonlabs.com/) — 出色的音乐管理与多房间播放系统
- [LRCLIB](https://lrclib.net/) — 开放、免费的同步歌词接口
- [Lato](https://www.latofonts.com/) — SIL Open Font License

---

<p align="center"><sub>如果这个项目对你有帮助，欢迎点一个 ⭐</sub></p>
