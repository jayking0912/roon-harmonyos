# 03. 鸿蒙原生客户端详细设计（ArkTS + C++ NDK）

> 目标平台：**HarmonyOS NEXT（API 12+）**  
> 架构原则：**ArkUI 原生界面 + TypeScript 业务状态层 + C++ NDK 音频引擎**，彻底零 Android/Mono/Bionic 历史依赖。

---

## 1. HAP 权限与工程配置（`module.json5`）

```json5
"requestPermissions": [
  { "name": "ohos.permission.INTERNET" },
  { "name": "ohos.permission.GET_NETWORK_INFO" },
  { "name": "ohos.permission.GET_WIFI_INFO" },
  {
    "name": "ohos.permission.KEEP_BACKGROUND_RUNNING",
    "reason": "$string:bg_audio_reason",
    "usedScene": { "abilities": ["EntryAbility"], "when": "inuse" }
  }
]
```

* `EntryAbility` 需在 `backgroundModes` 中声明 `"audioPlayback"`，以配合 `BackgroundTasksKit` 实现锁屏及退后台持续接收音频流。

---

## 2. 模块架构分层

### 2.1 连接管理与双模切换（`ets/network/`）

1. **`ServerProfileStore`（连接配置中心）**
   * 持久化存储用户配置的多套服务器 Profile：
     * `id`、`name`
     * `discoveryMode`: `'auto_lan' | 'manual_url'`
     * `lanCoreHost` / `lanCorePort`（局域网 SOOD 自动发现或手动填写的内网 IP）
     * `wanGatewayUrl`（手动配置的公网 URL，如 `https://roon.example.com`）
     * `authToken`（伴侣网关访问令牌）
     * `homeSsids`: `string[]`（触发自动走内网的 Wi-Fi 名称）
     * `lanCodec`: `'flac' | 'pcm'`，`wanCodec`: `'opus_256' | 'opus_192' | 'flac'`
     * `certPinSha256`: 可选自签证书指纹
2. **`NetworkSwitcher`（智能路由选择）**
   * 监听 `@ohos.net.connection` 与 `@ohos.wifiManager`：
     * 当连入 `homeSsids` 且内网探测可达（2 秒内响应）时，控制面直连局域网 Core/网关内网地址，音频流选无损 `FLAC`。
     * 当切换至蜂窝网络或外部 Wi-Fi 时，平滑切往 `wanGatewayUrl`（`wss://.../api` + `/ohos/audio/stream?codec=opus`），保持界面与播放列表不断联。
3. **`SoodDiscovery`（局域网 UDP 发现）**
   * 使用 `@ohos.net.socket` 创建 UDP Socket，向 `239.255.90.90:9003` 发送 SOOD 查询报文，解析响应提取局域网 Roon Core IP 与 `http_port`。（需真机验证多播收发权限与路由器组播隔离策略，并提供手动 IP 兜底输入。）
4. **`MooClient`（纯 ArkTS `MOO/1` 协议栈）**
   * 基于 `@ohos.net.webSocket`（支持自定义 TLS 请求头携带 `Authorization: Bearer ...`）解析/封装 `MOO/1` 二进制/文本消息头与 JSON 体。
   * 封装服务客户端：
     * `com.roonlabs.registry:1`（注册与扩展身份声明）
     * `com.roonlabs.transport:2`（Zone 订阅、Play/Pause/Seek/Next/Prev、Volume 控制、Queue 订阅）
     * `com.roonlabs.browse:1`（层级导航、搜索 `load`/`browse`、专辑/歌单加载）
     * `com.roonlabs.image:1` / HTTP `/api/image/...`（带本地内存与沙箱磁盘缓存的图片加载器）

---

### 2.2 Native C++ 音频引擎（`entry/src/main/cpp/`）

为了避免 ArkTS 主线程 GC 抖动影响连续音频输出，解码、缓冲和设备渲染全部下沉至 C++ NDK（编译目标 `aarch64-linux-ohos`）：

```text
WebSocket / HTTPS 流线程 (C++ libcurl / ArkTS 写入 NAPI)
         │
         ▼ [带 stream_epoch 标记的帧包]
  Lock-Free RingBuffer (无锁环形缓冲，默认可配 1.5s–4s 弱网抖动缓冲)
         │
         ▼
  Decoder Pipeline (libopus / libflac -> 交错 PCM float32 或 int16/int32)
         │
         ▼
  OHAudio (libohaudio.so: OH_AudioStreamBuilder + OH_AudioRenderer)
```

* **关键接口设计（`OhAudioOutput`）**：
  * 使用 `OH_AudioStreamBuilder_Create(&builder, AUDIOSTREAM_TYPE_RENDERER)`。
  * 设置 `AUDIOSTREAM_USAGE_MUSIC`、动态对齐当前流采样率（44.1k / 48k / 96k / 192kHz）与声道数（2ch）。
  * 实现 `OH_AudioRenderer_Callbacks`：
    * `OH_AudioRenderer_OnWriteData`：从已解码 PCM RingBuffer 拷贝数据；若处于缓冲欠载（Underrun），填充静音零值并上报缓冲状态给 ArkTS UI 显示加载动画。
    * `OH_AudioRenderer_OnInterruptEvent`：处理系统来电、闹钟、其他媒体抢占焦点（收到 `AUDIOSTREAM_INTERRUPT_FORCE` 暂停时自动同步通知 `MooClient` 暂停远端 Zone，避免本地静音但 Core 空跑进度）。
    * `OH_AudioRenderer_OnStreamEvent`：监听蓝牙耳机断开或 USB DAC 插入事件，必要时重建输出流或暂停保护听力。
* **Node-API (`napi`) 导出方法**：
  * `initEngine(sampleRate, channels, codec)`
  * `pushEncodedFrame(epoch: number, data: ArrayBuffer)`
  * `flushEpoch(newEpoch: number)`
  * `setPaused(paused: boolean)`
  * `setSoftVolume(linearGain: number)`
  * `getBufferStats(): { bufferedMs, underrunCount, currentEpoch, codec }`

---

### 2.3 系统媒体能力集成（`ets/media/`）

1. **`AvSessionController`（`@ohos.multimedia.avsession`）**
   * 创建 `audio` 类型会话，同步当前控制（或本机播放）Zone 的歌曲元数据（`title`、`artist`、`album`、`duration`、`mediaImage` 封面 `PixelMap`）与 `playbackState`（播放/暂停/进度位置）。
   * 监听系统播控中心、锁屏界面、实况窗与蓝牙耳机按键事件（`play` / `pause` / `playNext` / `playPrevious` / `seek`），并映射为 `MooClient` 的 `transport.control` 请求。
2. **`BackgroundAudioTask`（`@ohos.resourceschedule.backgroundTaskManager`）**
   * 当开启“本机播放”且进入播放态时，调用 `startBackgroundRunning` 申请 `AUDIO_PLAYBACK` 长时任务；停止播放或断开连接超过超时阈值后自动释放以省电。

---

## 3. ArkUI 页面规划与交互要点

| 页面 / 组件 | 核心功能 |
| :--- | :--- |
| **服务器连接与配置页** | 展示局域网自动发现的 Core 卡片；提供“添加/编辑公网伴侣 URL”弹窗（输入 URL、Token、SSID 绑定、内/外网音质偏好、连通性测试按钮）。 |
| **主导航框架** | 手机端采用底部 Tab（首页 / 曲库 / 搜索 / 设置）+ 顶部常驻或底部吸底 **Mini Player Bar**；平板/折叠屏展开态自动切换左侧 Sidebar + 右侧多栏详情布局。 |
| **曲库浏览与搜索页** | 基于 `MOO/1` `browse` 栈式或分栏导航：专辑、艺术家、作曲家、流派、歌单、TIDAL/Qobuz、Live Radio；支持懒加载列表与字母索引。 |
| **全屏正在播放页** | 封面主色提取动态渐变背景、歌词/曲目信息展示、精确进度条拖拽（`seek`）、信号路径与当前流音质徽章（如 `OPUS 256kbps` / `FLAC 96kHz/24bit`）、音量滑块与 Zone 切换入口。 |
| **Zone 与队列抽屉** | 快速切换控制目标（家中客厅音响 vs 鸿蒙手机本机输出），支持拖拽调整待播队列与 Zone 音量统一控制。 |

---

## 4. 真机重点验证清单（开发阶段必测）

1. **UDP 组播发现（`SOOD`）**：在真机 HarmonyOS NEXT Wi-Fi 环境下验证 `239.255.90.90:9003` UDP 收发是否受系统功耗或后台限制。
2. **后台音频流连续性**：锁屏播放 1 小时以上，观察 `OHAudio` + `AUDIO_PLAYBACK` 长时任务 + WebSocket 心跳是否会被系统挂起冻结。
3. **跨网切换恢复**：播放过程中关闭 Wi-Fi 切入 5G，验证 `NetworkSwitcher` 重连 `wanUrl` 并切换为 Opus 流后的断流衔接时长。
4. **外接 USB DAC 适配**：插入便携解码耳放（小尾巴），测试 `OHAudio` 实际协商出的设备采样率与位深表现。
