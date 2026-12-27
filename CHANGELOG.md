# Changelog

All notable changes to PromptPanel are tracked here.

The format is based on Keep a Changelog, and this project uses Conventional Commits for commit messages.

## [Unreleased]

### Changed

- Mac 内容库在后台准备排序与筛选统计，按需生成列表摘要。参考词库直接查询所选来源，快捷面板沿用数据库排序。
- Android 搜索中文、数字和常用英文词时减少长正文的大小写转换，保留中英混合查询和原文高亮。

### Fixed

- Mac 文件同步首次创建文件后，通过临时目录别名或真实目录再次同步时，内容没有变化就不再重复写入。
- Mac 切换分组时遇到数据刷新，仍能清除失效的筛选。搜索结果返回前若清空了正在编辑的正文，列表和编辑区会停在原词条，修正后再查询。
- Mac 快速切换词条后，历史只显示当前词条的版本。恢复前会保留尚未进入历史的编辑。
- Mac 同步带来相同时间戳的新正文时，搜索结果和预览会及时刷新。切换搜索或类型后，旧的键盘操作不会落到新结果上。
- Mac 搜索符号时避免匹配标签的存储格式，粘贴大量短词时保留全部搜索条件。
- Mac 保存行内编辑后会重新核对当前搜索结果。粘贴含空字符的关键词或标签时，不再误匹配空字符之前的内容。

## [1.9.1] - 2026-12-27

macOS 和 Android 同步更新至 1.9.1（构建 22）。升级前建议先备份内容库，保留原应用数据。

### Fixed

- **Android 保存与恢复。** 速记和编辑器分别加密暂存草稿。词库写入成功后才清理对应草稿并提示成功。保存或批量清理失败时可重试。应用意外退出后，可以逐条找回已暂存的内容。
- **跨设备编辑。** 手机编辑期间收到同步更新，标题和正文分别合并。双方修改同一字段时会提示确认，另一版标题和正文保留在历史中。
- **标签和搜索。** 手机保留完整长标签，支持全角井号。新词条被搜索条件隐藏时，点「查看」可直接打开，返回后保留原来的搜索结果。
- **横屏和输入法。** 修复键盘收起时首次点击未打开词条的问题。小屏横向编辑时，保存和放弃移到顶部。速记按钮标明「存为待办」或「存为便签」。
- **内存占用。** 修复内存较小的 Android 设备保存或同步大词库时可能发生的崩溃。

### Changed

- **大词库。** Android 按可见区域加载列表，历史版本每次加载 10 条。连续速记可共用一次词库写入，大快照分段传输以减少输入停顿。
- **Mac 与网页预览。** Mac 内容库标准密度下为标题留出整行。网页预览修正数字键复制和正文预览快捷键提示，Mac 原生快捷键保持不变。

### Upgrade

- **macOS 14 及以上。** 通用 DMG 和 ZIP 支持 Apple Silicon 与 Intel。沿用 ad-hoc 签名，未经 Apple 公证，系统可能拦截首次打开。请退出旧版后手动替换应用，未启用 Sparkle 自动安装。
- **Android。** 在「设置 → 偏好 → 应用更新」检查更新，或下载 APK 覆盖安装。沿用上一版签名，首次启动会迁移本机草稿。请勿卸载旧版或清除数据。

## [1.9.0] - 2026-12-27

macOS 与 Android 同步发布 1.9.0（构建 21）。Mac 提供 Apple Silicon 和 Intel 通用 DMG、ZIP。Android 提供沿用原签名的 APK。发布页附有 `SHA256SUMS.txt`。

### Added

- **搜索命中片段。** 长正文中的匹配词会出现在结果行内，紧凑模式也能看到。标题、正文和标签可跨字段匹配多个关键词，支持全角 `＃`。复制、执行和编辑仍使用完整内容。
- **组合筛选。** 类型和标签的计数会考虑另一项条件。修改搜索词时保留筛选，零结果时可仅清除筛选。Android 增加标签查找，弹窗返回时恢复焦点。
- **独立配色。** Mac 新增与 Android 一致的黑白、海蓝、松绿和琥珀四套配色。切换明暗模式后保留本机选择。

### Upgrade

- **macOS 14 及以上。** 从应用内检查更新并打开 GitHub 发布页。备份后退出应用，手动替换 `PromptPanel.app`。Mac 版使用 ad-hoc 签名，未经 Apple 公证，系统可能拦截首次启动。未启用 Sparkle 自动安装。
- **Android。** 在「设置 → 偏好 → 应用更新」检查并确认安装，或下载 APK 覆盖安装。保留旧应用和本机数据，遇到签名不一致时请停止。

### Fixed

- **更新镜像。** 同一发行页包含不同平台版本时，根据客户端返回对应安装包的版本号，避免附件顺序改变更新结果。
- **同步设置。** Mac 测试连接不会保存配置或触发同步，令牌写入失败时保留原服务地址。Android 使用独立标识区分同步目标，避免把访问令牌写入 WebView 同步进度。
- **手机交互。** 速记和编辑器分别保留本机草稿。返回时逐层退出弹窗、搜索和筛选，恢复列表位置。右滑只切换待办，变向滚动或多指触屏会取消滑动操作。剪贴板导入使用确认过的预览内容。
- **Mac 交互。** 未完成的编辑可阻止切换筛选和拖放。把速记存入其他分组时保留当前选中行。空输入时按速记快捷键进入输入模式，按 Esc 收起快捷面板保留写到一半的速记。
- **多设备同步。** 在一台设备上批量清理的词条不再被另一台设备推回来；设备时钟不一致时，新修改不会再输给旧数据；两端同一时刻的修改会收敛到同一份，落败的文字保留在历史版本。“仅拉取”或更换同步目标后，本机未上传的改动仍会继续上传。
- **数据安全。** 权限不足、磁盘满等临时错误不再被当成数据库损坏；凭据读取失败不再视为“未设置”；切换置顶、类型、完成状态不再覆盖同时写入的正文；自动更新替换失败时保留旧版本。
- **主窗口与快捷面板。** 后台同步不再重置面板选中项；面板自动收起不再丢掉没写完的便签；自动保存失败会明确提示；弹窗里有未保存内容时，关闭或退出会先确认。
- **手机端。** 本地数据读取失败时不再用示例数据覆盖；日期按本地时区显示；后台同步只使用已保存的地址和令牌。

### Changed

- **界面与操作体验。**
  - 主窗口和参考窗口的顶栏与系统标题栏合成一行，不再有一条空标题栏。
  - 字号统一为 11–20 六档，控件统一为 26 / 30 两种高度；等宽字体只留给路径、地址、令牌、版本号和代码。
  - Mac 与手机端采用高对比黑白灰配色。内容库支持收起侧栏，搜索与筛选固定在列表上方，速记固定在底部。
  - Mac 内容库与快捷面板可以分别选择紧凑、标准或详细。标准模式保留一行摘要，省去与标题相同的首行。原有的面板紧凑设置会保留。
  - 参考词库可以展开正文，设置按使用场景分为五组。
  - 图标按钮补上无障碍标签。
  - 手机端默认进入速记，顶部反色输入区直接写便签或待办，底部加号打开完整编辑器。搜索支持类型和标签组合筛选，点列表右侧可直接复制。全屏编辑器支持长标题、草稿恢复和展开历史版本。
  - 手机端列表密度可选紧凑、标准和详细。默认显示一行摘要，省去与标题重复的首行。速记框空闲时收起，输入时展开。
  - 手机端适配小屏、横屏、平板、深浅色和系统返回手势。测试连接时保留原有同步配置。
- 清理已完成项前显示数量并确认。Mac 端按当前列表范围清理，手机端只清理未归档分组中的已完成待办。
- 剪贴板存为便签时原样保存，不再从正文里提取 `#标签`。手动输入的便签仍支持 `#标签`。
- 同步地址和令牌只在保存后生效。
- 同步服务端升级至 `v2.4.0`：依赖写入 `server/requirements.txt`；缺少 `cryptography` 时拒绝启动，除非设置 `PP_SYNC_ALLOW_PLAINTEXT=1`；新增连接数与并发合并数上限。

## [Android 1.8.2] - 2026-12-27

- 在「设置 → 偏好 → 界面配色」选择黑白、海蓝、松绿或琥珀。配色与深浅主题独立，重启后保留。
- 正式 APK 的构建号升至 20，沿用原签名。旧版无法启动时可以直接覆盖安装，切勿先卸载或清除数据。
- 以 AES-GCM 加密取代 Base64 存储回退。启动时迁移词库、快照和同步凭据，核对密文后再清理旧偏好项。原密钥缺失或迁移失败时保留原数据，暂停写入与同步。
- 修复部分设备启动时的系统栏初始化崩溃，兼容 Android 10 自带的 WebView 74。旧系统若出现页面无法加载的提示，请更新系统 WebView。
- 更新检查优先读取 APK 文件名中的版本号。复制下载链接时保留反向代理子路径，移除 URL 中的登录信息、查询参数和片段。

## [1.8.1] - 2026-11-24

稳定性与多设备同步专项优化（`1.8.1+19`）：根治开源无团队签名构建跨版本升级后的钥匙串令牌丢失隐患，打通菜单栏与设置页全链路同步异常可观测性，并修复跨端反向代理子路径更新与服务端扫描噪音。

### Fixed & Improved

- **签名感知加密凭据存储与防误删保护（`SettingsRepository` / `MainWindowViewModel` / `SettingsView`）。**
  - 引入 `CloudSyncSecretLoadStatus`（`.loaded` / `.missing` / `.accessDenied`），彻底消除 `KeychainCloudSyncSecretStore` 遇 `errSecInteractionNotAllowed` 时静默返回空令牌的隐患。
  - 新增 `EncryptedFileCloudSyncSecretStore`（POSIX `0600`、`AES-256-GCM`、`HKDF-SHA256` 绑定本机 `IOPlatformUUID` 与用户名，存放于 `promptpanel.db` 外部，绝不进入数据库备份、导出或诊断包）与 `CodeSignAwareCloudSyncSecretStore`：Developer ID 签名优先使用系统钥匙串，开源自构建 / ad-hoc 签名优先使用本机加密凭据文件并自动迁移旧钥匙串令牌，后续版本升级不再因 CDHash 变化丢失令牌或弹出系统授权框。
  - 当旧钥匙串令牌被系统拒绝读取时，保存其他同步配置绝不清空既有凭据，并在界面与健康条中明确指引重新确认。
- **全链路同步异常可观测性与交互修正（`MainWindowViewModel` / `SettingsView` / `TrayManager` / `AppDelegate` / `MainWindowView`）。**
  - 菜单栏托盘新增实时「云端同步」状态项（正常/待上传/同步中/异常），点击直达同步设置；设置页顶部健康条接入云同步异常与非法远程 `http://` 端点拦截提醒，地址输入框下方即时展示协议校验提示，避免后台静默断连。
  - 修正主窗口词条删除确认弹窗文案，明确提示可在 30 天回收站按条恢复。
- **跨端反向代理子路径下载修复与同步服务端 `v2.3.1` 加固（`UpdaterService` / `UpdateDownloadTask.java` / `server/promptpanel_sync_server.py`）。**
  - 修复 macOS 与 Android 端通过带子路径的反向代理（如 `https://example.com/promptpanel-sync/v1/sync`）拉取镜像更新包时丢弃子路径前缀导致 404 的问题。
  - 同步服务端升级至 `v2.3.1`：新增 `PromptPanelThreadingHTTPServer` 将外网断连/扫描异常折叠为单行结构化 JSON 日志并启用 `allow_reuse_address`；新增 `PP_SYNC_TRUSTED_PROXIES` 可信反代白名单解析 `X-Real-IP` / `X-Forwarded-For`，保障多设备经 HTTPS 反代接入时的真实来源日志与独立鉴权限流。

## [1.8.0] - 2026-11-21

PromptPanel 全新基线版本（`1.8.0+18`）：围绕**多设备智能双向同步与清晰可观测 UI**、**`Ctrl+C` 与快捷键全局/局部防护**、**词条与分类逻辑一致性重构**、**`entry_tags` 索引与全链路性能优化**，以及 **macOS 原生视觉与毛玻璃/自适应 HUD 精修**完成系统性升级。

### Added & Improved

- **多设备智能双向同步、乐观锁并发防护与清晰同步 UI（`CloudSyncService` / `AppSettings` / `server/promptpanel_sync_server.py` / `mobile/android/assets/index.html` / `MainWindowView` / `SettingsView`）。**
  - **智能双向同步与显式模式**：默认「立即双向同步」与自动同步严格执行 `Pull → 确定性 Merge → 条件 Push`（仅当 `local_mutation_seq` 推进或本地存在未上云变更时才发起 `POST`，本地无新增修改时不盲推覆盖）；新增显式 `.pullOnly`（「仅从云端拉取合并」）与二次确认的 `.forcePushLocal`（「强制以本机覆盖云端」），本地文件/iCloud 同步引入 `NSFileCoordinator` 与 `SHA256` 写前并发校验。
  - **服务端乐观锁与墓碑防复活**：服务端 `GET /v1/sync` 返回 `ETag`、`serverRevision` 与 `serverTime`；`POST /v1/sync` 支持 `expectedRevision` / `If-Match` 与 `strictConflict` 冲突检测（`409 Conflict` 自动触发客户端 `Pull → Merge → Retry` 重试闭环，同时向后兼容旧客户端并返回 `rebased: true`）；修复孤儿活跃词条自动复活已软删非内置分组的缺陷（改为安全迁移至默认活跃分组并统计 `orphansMigrated`）；统一熔断统计排除 `isCompleted` 待办，支持用户主动批量删除确认标记；本地纯使用计数变更（`usage_dirty`）不再推高 `local_mutation_seq` 触发全量重传，彻底消除异步同步飞行途中并发编辑漏传的 TOCTOU 漏洞。
  - **全端同步可观测 UI 与 30 天回收站**：主窗口顶栏新增实时同步状态胶囊与详情 Popover（支持一键双向同步及查看模式、云端版本 `r<rev>`、上次方向与分项计数）；设置页右上角接入 `SyncStatusBadge`、多行「同步状态与遥测概览」卡片、配置未保存提示、401/403 自动暂停鉴权提示条，以及折叠「高级操作」菜单中的「最近 30 天已删除（按条恢复）」回收站弹窗（取代全历史一键复活）；Android 端修复三处 `ep` 未定义 `ReferenceError`、持久化同步运行时游标、遇 `401/403` 自动暂停轮询并对齐同步卡片与「仅拉取云端合并」按钮。

- **`Ctrl+C` 与快捷键全局及局部安全防护（`HotkeyService` / `HotkeyRecorderField` / `KeyAwareSearchField` / `QuickPanelViewModel` / `MainWindowViewModel` / `PanelService` / `ExecuteService` / `ClipboardService` / `PasteService` / `AppDelegate`）。**
  - **高危终端/系统保留键隔离**：`HotkeyService` 与 `HotkeyRecorderField` 明确拦截 `Ctrl+C`、`Ctrl+D`、`Ctrl+Z`、`Ctrl+\` 与系统/菜单保留键（`Cmd+C`/`V`/`X`/`A`/`Z`/`Q`/`W`/`H`/`M` 等），启动时自动清理历史误存的危险全局绑定；引入 `HotkeyRecordingCoordinator` 单点协调多录制芯片的全局热键暂停与恢复竞态。
  - **精确硬件 `keyCode` 映射与局部按键防护**：`QuickPanelViewModel.panelKeyCommand` 与 `MainWindowViewModel.mainWindowKeyCommand` 优先基于硬件 `keyCode` + 精确修饰键集合判断（兼容非拉丁/中文输入法，严防 `Ctrl+C` 误触发复制）；修复 `KeyAwareSearchField` 与 `QuickJotInputField` 在 `Ctrl+Enter` / `Cmd+Enter` 下误提交、`⌥↩` 与 `⇧↩` 行为不一致的问题；移除内容库隐形 `⌘S` 按钮，无未保存改动时不再空写库或生成冗余历史版本；弹窗打开时屏蔽主窗口快捷键，为参考窗口补齐 `Esc` / `⌘W` / `⌘,` 拦截；`PanelService.hasActiveTextSelection` 覆盖预览浮层划选，避免划选文本按 `⌘C` 误复制整条；`QuickPanelViewModel.copySelectionOnly` 统一经 `ExecuteService.resolveAndCopyEntry` 展开动态占位符并尊重 `isPanelPinned` 固定面板状态。
  - **剪贴板快照、物理修饰键等待与终端护栏增强**：`PasteService` 发送模拟粘贴前等待物理修饰键释放（带超时保护）；`ClipboardService` 与 `ExecuteService` 在原剪贴板为空或超大时同样使用 `TransientType` 标记并修复连续快速执行时的恢复竞态；终端识别扩展覆盖 VS Code、Cursor、Windsurf、JetBrains、Tabby、WezTerm、Alacritty、Rio 等，规范换行并剥离末尾换行符。

- **词条管理与分类逻辑一致性重构（`EntryRepository` / `ProjectRepository` / `LibraryTransferService` / `MainWindowViewModel` / `QuickPanelViewModel` / `LibraryView` / `MainWindowView` / `ReferenceLibraryWindowView`）。**
  - **「全部内容」与活跃目标项目统一**：主窗口「全部内容」、`totalEntryCount`、清理已完成、快捷面板及参考窗口统一排除已归档项目；`fetchActiveTargetProjects` 与编辑/迁移/克隆目标列表包含 `速记与待办`（`inboxProject`）且严格禁止迁入已归档项目。
  - **原子字段级编辑与组合筛选**：`EntryRepository.updateEditableFields` 在写事务内重读最新行，仅更新编辑字段而不覆盖并发 `useCount`/`lastUsedAt`，遇到已软删词条返回 `.deletedOrMissing` 绝不复活；解除 `entryKindFilter` 与 `entryTagFilter` 互斥，支持「类型 + 标签」组合筛选并在切组/搜索变化时自动清理失效过滤器；取消主窗口搜索硬编码 `LIMIT 100` 截断；修复恢复历史版本前未取消防抖保存、空正文切换分组选区回滚错位及空白/重名项目与系统分组重命名防护。

- **数据库 `entry_tags` 索引与全链路性能优化（`Migrations` V9 / `DatabaseManager` / `EntryRepository` / `EntryRanking` / `QuickPanelViewModel` / `MainWindowViewModel` / `DesignComponents` / `UpdaterService`）。**
  - **SQLite V9 `entry_tags` 索引表与一次注册函数**：新增 `v9_entry_tags_index_table` 迁移及 `idx_entry_tags_tag_lower` 索引，标签筛选淘汰逐行 `NSLock + JSONDecoder` 解码改走索引查询；`pp_icontains` 在 `DatabaseManager.prepareDatabase` 一次性注册；`EntryRanking` 增加零使用短路与时间戳数值快速路径；`.entryUsageDidChange` 与内容写入解耦，使用词条不再触发 2 秒全量云同步。
  - **防抖、缓存与内存收敛**：面板搜索防抖调整为 `40ms`，参考库与版本历史分别接入 `150ms` / `80ms` 防抖；`QuickPanelViewModel` 缓存 `entryIndexById`，列表行采用时间桶缓存的 `PPRelativeTimeFormatter`，`lastInlineVersionSnapshotAtByEntryId` 限制最近 200 条 LRU 裁剪，`UpdaterService` 补齐 `deinit` 定时器清理。

- **全界面 macOS 原生视觉与毛玻璃/自适应 HUD 精修（`Constants` / `AppTheme` / `DesignComponents` / `QuickPanelView` / `MainWindowView` / `LibraryView` / `SettingsView` / `ReferenceLibraryWindowView` / `ToastService` / `TrayManager` / `AppDelegate`）。**
  - **表面材质、对比度与设计原语**：拉开 Light 模式 `bg` / `surface` / `surfaceRaised` 层级与辅助文字对比度，收敛 `EntryLevel` 彩虹染色；`QuickPanelView` 接入 `.hudWindow` 毛玻璃、`LibraryView` 侧栏接入 `.sidebar` 毛玻璃并支持左右分栏拖拽调宽；主窗口与参考窗口启用透明一体化标题栏消除色差断层；统一 `PPActionButton`、`PPInteractiveButtonStyle`、`.focusableInputSurface` 与分主题 `.themedShadow`。
  - **组件降噪与细节打磨**：清理 `LibraryView` 中 5 处透明 `Menu` 遮罩 Hack 并补齐行拖拽 `.draggable(entry.id)`、修复 hover 操作条文字遮挡及待保存状态文案；`QuickPanelView` 仅在指针悬停时显示行快捷操作（保留键盘选中行元信息）、放宽行高至 `28pt / 32pt`、修复预览标签溢出与底栏提示；`ToastService` 改为顶部居中自适应尺寸毛玻璃 HUD（带淡入淡出动画）；`TrayManager` 补充 SF Symbol 兼容回退。

[1.9.1]: https://github.com/qilaidev/PromptPanel/releases/tag/v1.9.1
[1.9.0]: https://github.com/qilaidev/PromptPanel/releases/tag/v1.9.0
[Android 1.8.2]: https://github.com/qilaidev/PromptPanel/releases/tag/v1.8.2-android
[1.8.1]: https://github.com/qilaidev/PromptPanel/tree/bf53a13
[1.8.0]: https://github.com/qilaidev/PromptPanel/releases/tag/v1.8.0
