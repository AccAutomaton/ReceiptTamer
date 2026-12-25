<div align="center">
  <img src="assets/icon.png" width="104" alt="ReceiptTamer 应用图标">
  <h1>ReceiptTamer</h1>
  <p>把外卖订单截图和电子发票整理成报销材料。</p>
  <p>
    <a href="https://github.com/AccAutomaton/ReceiptTamer/releases/tag/v2.0.0"><img src="https://img.shields.io/badge/version-2.0.0-1264DB" alt="Version 2.0.0"></a>
    <img src="https://img.shields.io/badge/platform-Android%207.0%2B-1264DB" alt="Android 7.0+">
    <img src="https://img.shields.io/badge/architecture-arm64--v8a-52686A" alt="arm64-v8a">
    <img src="https://img.shields.io/badge/Flutter-3.50-52686A" alt="Flutter 3.50">
  </p>
  <p>
    <a href="https://github.com/AccAutomaton/ReceiptTamer/releases/download/v2.0.0/receipt-tamer-v2.0.0.apk"><strong>下载 Android 安装包</strong></a> ·
    <a href="https://github.com/AccAutomaton/ReceiptTamer/releases/tag/v2.0.0">更新说明</a> ·
    <a href="assets/docs/privacy_policy.md">隐私政策</a>
  </p>
</div>

ReceiptTamer 可以把一家店分几次下的订单关联到同一张发票，分别核对实付金额和开票金额，生成**用餐证明 PDF、发票合集 PDF 和用餐明细 XLSX**。无需注册，手工录入、查账、关联和导出都能离线完成。

**2.0 新增对话助手。** 把多张截图和多份 PDF 一起分享给 ReceiptTamer，选择「通过助手录入」。文件先进入输入框，点发送后助手才开始处理。你可以让它查重、录入、查账或匹配发票，也可以继续从首页右上角的加号手工录入。

## 应用截图

<table>
  <tr>
    <td align="center" width="25%"><img src="test/goldens/baselines/home-feed-android_regular-light-1.0.png" alt="首页显示待关联订单和最近订单"><br><sub>首页</sub></td>
    <td align="center" width="25%"><img src="test/goldens/baselines/relief-shell-android_regular-light-1.0.png" alt="按月查看订单和关联状态"><br><sub>订单</sub></td>
    <td align="center" width="25%"><img src="test/goldens/baselines/invoice-shell-android_regular-light-1.0.png" alt="按月查看发票和关联订单数"><br><sub>发票</sub></td>
    <td align="center" width="25%"><img src="test/goldens/baselines/reimbursement-android_regular-light-1.0.png" alt="选择报销订单时一同带入同票订单"><br><sub>报销</sub></td>
  </tr>
</table>

以上为演示数据。还可以查看[助手](test/goldens/baselines/assistant-android_regular-light-1.0.png)、[关联检查](test/goldens/baselines/reimbursement-check-android_regular-light-1.0.png)和[快捷导出](test/goldens/baselines/quick-invoices-android_regular-light-1.0.png)。

## 第一次使用

### 通过助手整理

在底部「助手」中选择「模型供应商」并连接支持工具调用的云端模型。点输入框左侧的加号，选择「拍照」「照片」或「文件」。也可以从其他应用分享图片和 PDF。

| 想做的事 | 可以这样说 |
| --- | --- |
| 先检查附件 | 只查重，列出已经录过的订单，先不要入库。 |
| 批量录入 | 把新订单和发票录进去，试着关联，拿不准的先问我。 |
| 找同店合开的发票 | 这张票可能合开了几笔午餐，实付含配送费，帮我找出对应的订单。 |
| 报销前检查 | 查一下上个月还有哪些订单没关联发票，按店铺列出来。 |

**只发附件也会触发入账。** 助手会尝试查重、保存和关联。只想检查时，请在发送前写明「仅预览」或「只查重」。查询结果可以展开查看，写入记录旁的回滚按钮可以撤销该步及后续写入。

### 手工录入与报销

1. 在首页点「＋」，选择「添加订单」或「添加发票」。可以手填，也可以先识别再核对。
2. 在发票详情中关联订单，或从首页「待关联订单」按店铺批量处理。每笔订单最多关联一张发票。
3. 打开「报销」，按订单或发票选择范围。按订单导出时可点「检查关联」核对漏项，留意同一张发票带入的其他订单。
4. 点「下一步」选择材料。生成后可逐项预览、分享、重试，或将成功项打包为 ZIP。

## 核心能力

### 订单与发票管理

- 按业务日期组织连续月份账页，支持搜索、今日/月度筛选和关联状态筛选。
- 首页集中展示订单、发票、待关联订单和最近收录记录。
- 发票支持图片与 PDF 附件，并可关联一笔或多笔订单。
- 「待关联订单」按店铺汇总未关联订单，可批量选择后直接新建发票并写入关联。
- 跨发票转移订单时，会展示原发票、目标发票、受影响订单和金额，并要求二次确认。
- 保存前按附件内容、订单号/发票号，以及商家或销售方＋日期＋金额分级提示重复记录；应用不会未经确认自动删除数据。

### 手工表单的三种录入方式

| 方式 | 数据处理 | 适合场景 |
|---|---|---|
| 纯手工 | 不调用识别模型 | 不想配置模型，或只需录入少量资料 |
| 本地模型 | RapidOCR 在设备上提取文字，Qwen3.5-0.8B 通过 MNN 在本机结构化 | 优先考虑隐私、离线使用，可接受首次下载/导入模型 |
| 云端模型 | 默认 `deepseek-flash`，连接后显示供应商返回的模型名称，可选其他模型和兼容服务 | 接受云端处理与服务商费用，可单独授权直接识别图片 |

### 助手与模型供应商

助手在本机运行 `dart_agent_core`，由已连接的云端模型按需调用账本工具。表单的本地识别可以独立使用。

- 从助手顶部的「模型供应商」或「设置 → 模型管理」进入配置页。连接后，助手顶部显示当前模型名称或 ID。可手动填写模型 ID，也可从供应商返回的列表中选择。
- 使用 DeepSeek 时打开 [DeepSeek 官方密钥页](https://platform.deepseek.com/api_keys)。用浏览器登录并创建专用 API Key，返回应用选择「粘贴并连接」或手动输入。验证只查询模型和账户余额，应用不会读取登录密码。
- 通过「拍照」「照片」「文件」添加图片或 PDF，可多选并混合发送。系统分享可选择「通过助手录入」。在「设置 → 共享文件接收方式」选择「助手」后，文件直接放入草稿，仍需点发送。
- 发送消息后，当前模型可接收文字、支持的图片、PDF 提取文字、相关上下文和工具查询结果。单独发送附件表示委托助手整理、查重、入库并尝试关联。仅需核对时请写明「只查重」或「仅预览」。助手可以直接操作账本，不逐份询问。
- 连续查询会折叠显示，可展开查看条件和结果。写入卡片旁的回滚按钮可撤销该步及后续写入并同步回退消息。回滚期限 30 天，手动修改或单号冲突可能阻止回滚。回滚无法撤回已发送的请求、费用或已导出的文件。
- 可按日期查看聊天。自动压缩和手动清除上下文会显示分隔线。更换供应商前如需隔离历史上下文，请先清除上下文。已保存的偏好可请助手更正或忘记。
- 进度通知默认启用，首次对话按系统要求申请权限。可从通知返回应用或停止任务。Android 16 及以上的多附件任务可显示实时进度，具体呈现由系统决定。
- 连接成功后，订单和发票识别自动使用所选模型。支持图片的模型直接接收原图，纯文本模型和 PDF 只发送本机提取的文字。文字和图片首次上传分别确认。选择「断开连接 → 仅撤销上传授权」可重置授权并保留连接。断开后恢复原本的本地识别选择。
- 选择「自定义（OpenAI 兼容）」时，填写 HTTPS 基础地址、模型 ID 和对应服务的 API Key。接口需支持 `/models` 和 `/chat/completions`。切换地址需重新输入密钥。助手查账工具、图片输入需所选模型支持。
- 仅 DeepSeek 官方连接显示账户余额。本机用量按当前连接统计今日和本月的请求，仅对默认官方模型按[官方价格](https://api-docs.deepseek.com/zh-cn/quick_start/pricing/)估算已确认的费用。未确认的请求单列，完整账单以平台为准。
- 旧云端配置默认停用，只有已选用 DeepSeek 官方端点的密钥可以经确认复用。可删除旧连接。断开会移除本机密钥，在官网才能撤销已签发的密钥。

### 单据识别

- 订单可提取店铺名称、实付金额、下单时间和订单号，并根据时间辅助归类早餐、午餐或晚餐。
- 发票可提取发票号码、开票日期、价税合计和销售方名称。

所有字段均可手工修改。表单和助手优先从 PDF 提取文字。单页扫描件没有可用文字时，会在设备上尝试 OCR。多页扫描件可拆分后识别或手工录入。助手只在各页票号一致、字段无冲突时将多页 PDF 作为一张发票自动录入。

### 一票多单与金额分配

一张发票可以对应多笔订单，但一笔订单只能归属一张发票。导出时，ReceiptTamer 会按关联订单金额比例分配发票金额，并保证各笔分配额的汇总与发票总额一致。

例如，两笔订单各实付 20 元，其中包含配送费，餐厅合开了 36 元的发票。明细中每笔分配 18 元，实付总额仍为 40 元，开票总额为 36 元。

用餐证明会为一票多单明确显示“本单分配额 / 整票额”。即使只从某笔订单发起快捷导出，金额分配仍以该发票的全部关联订单为基数，避免不同入口产生不同结果。

### 三类报销材料

| 材料 | 格式与内容 |
|---|---|
| 用餐证明 | A4 PDF，每页以 2×2 排列四张订单截图，标注日期、餐时和金额 |
| 发票合集 | A4 PDF，每页最多排两个原件页。图片自动适配方向，多页 PDF 可选全部页或每份仅首页，备注和订单时间只标在每份首页 |
| 用餐明细 | XLSX，按日期及早餐/午餐/晚餐汇总订单实付、发票分配额和总计 |

两类 PDF 分别检查各自所需的原件。明细表根据账本生成，导出时分别核对实付与开票总额。如果旧数据缺少订单日期或餐时，可从失败项进入订单详情补齐。每项材料独立记录结果，成功项可打开、预览或分享，失败项可单独重试。修改账本后请重新生成材料。

## 数据、隐私与备份

### 本地优先

- 无需账号，订单、发票、关联关系和原始附件默认存放在应用沙箱。
- 连接模型供应商本身不会上传单据。表单首次上传文字或图片时分别确认。助手按发送时的委托处理资料。
- Android Keystore 保护用于加密 API Key 的密钥。凭据、会话、用量和授权均不进入应用备份。
- 应用未集成广告、行为分析或推送 SDK。
- 网络用于检查更新、下载可选本地模型、验证和刷新连接，以及用户确认的云端请求。

生成的报销材料、备份和手动导出的日志包位于公共下载目录。卸载应用后这些文件仍会保留。

```text
Download/ReceiptTamer/
├── materials/YYYYMMDD/
│   ├── 用餐证明_*.pdf
│   ├── 发票_*.pdf
│   └── 用餐明细_*.xlsx
├── backup/YYYYMMDD/
│   └── ReceiptTamer_Backup_*.zip
└── logs/
```

完整说明见 [隐私政策](assets/docs/privacy_policy.md)。

### 备份与还原

备份包只包含有效的订单、发票、关联关系、引用的原件和清单。支持旧版备份。覆盖还原会清除当前助手聊天、偏好和回滚点。增量还原保留聊天和偏好，有实际变更时重置上下文及回滚点。

```text
backup.zip
├── manifest.json
├── database/receipt_tamer.db
├── images/
└── pdfs/
```

备份不包含云端 API key、本地模型、应用偏好、日志、缓存或已经导出的报销材料。

还原前，ReceiptTamer 会检查 ZIP 结构、清单计数、SQLite 完整性、外键、数据库版本、必需表列、业务字段和附件。

- **覆盖还原**：经过隔离暂存、完整复验和原子替换后，用备份数据替换当前数据。
- **增量还原**：保留当前数据，按记录指纹跳过已导入内容；关系冲突保留现有关系并给出警告。

## 安装与使用要求

本次正式版提供简体中文界面，适用于 **Android 7.0（API 24）及以上的 64 位 ARM 设备**（`arm64-v8a`）。

从 [GitHub Releases](https://github.com/AccAutomaton/ReceiptTamer/releases/tag/v2.0.0) 下载 `receipt-tamer-v2.0.0.apk`。首次安装时，Android 可能要求允许当前文件管理器或浏览器安装应用。

从 1.0.0 升级时，建议先在「设置 → 备份与还原」创建备份，再直接覆盖安装，保留现有账本。升级后如需继续使用云端模型，请在「设置 → 模型管理」检查连接。

应用支持跟随系统浅色/暗色主题、edge-to-edge 系统栏、文字缩放和减少动态效果设置。

## 技术实现

- Flutter 3.50、Dart 3.14、flutter_miuix、GoRouter。
- dart_agent_core 3.0.0 在本机调度助手工具、管理上下文和处理流式响应。DeepSeekAdapter 连接 DeepSeek 或用户配置的兼容服务。
- Riverpod 3、Freezed、JSON Serializable。
- SQLite / sqflite，当前数据库版本为 3。
- Syncfusion PDF 与 XlsIO 生成报销材料。
- pdfrx / PDFium 用于发票 PDF 预览、渲染和字体兜底。
- RapidOcrAndroidOnnx / ONNX Runtime、MNN、Qwen3.5-0.8B。
- Kotlin、C++、JNI 与 Flutter MethodChannel 负责 Android 原生桥接。
- 从 Android 10 起通过 MediaStore 保存到公共下载目录。Android 7–9 按需申请存储权限。

### 项目结构

```text
lib/
├── application/
│   └── assistant/   # 对话、账本工具、上下文与回滚
├── core/            # 常量、日志、主题和通用工具
├── data/
│   ├── models/      # 订单、发票、关系及导出模型
│   ├── datasources/ # SQLite 表与数据库生命周期
│   ├── repositories/
│   └── services/    # OCR、LLM、导出、备份、清理和更新
├── presentation/
│   ├── providers/   # Riverpod 状态与只读投影
│   ├── screens/
│   └── widgets/
└── router/

android/app/
├── src/main/kotlin/ # Android 桥接、存储、OCR/LLM 调度
├── src/main/cpp/    # MNN JNI
├── src/main/jniLibs/ # arm64-v8a 原生库
└── libs/            # RapidOcrAndroidOnnx AAR

assets/              # 字体、隐私政策和开源信息
test/                # 单元、Widget、SQLite 性能与 Golden 测试
integration_test/    # 原生 PDF 与 OCR、Android profile 流程
```

## 本地开发

本地开发和截图回归使用以下环境。

- Flutter 3.50.3，内含 Dart 3.14.3。
- Android SDK Platform 37.2、NDK 28.2.13676358、CMake 3.18.1。
- Gradle Wrapper 9.6.0、Android Gradle Plugin 9.4.0、Kotlin 2.4.20。Java 和 Kotlin 均生成 JVM 17 字节码。
- Git LFS 用于检出 Android OCR 的 AAR。构建前确认 `android/app/libs/` 中为实际二进制文件。

```powershell
flutter pub get --enforce-lockfile
flutter run
```

构建 ARM64 发布包前请在本机配置 `android/key.properties` 和签名密钥。从调试或集成测试切到发布构建时，让 Flutter 重新生成对应的插件注册表。

```powershell
flutter build apk --release --target-platform android-arm64
```

### 自动化测试

```powershell
flutter test
```

仓库包含业务单元测试、Widget 流程测试、真实 Flutter Golden 和 SQLite 查询性能测试。另可在专用 Android 测试设备上验证 PDFium 渲染和 OCR 识别。测试会安装和卸载同包名应用，请使用空白模拟器。测试页在设备上生成，无需个人单据。

```powershell
flutter devices
flutter test -d "设备编号" integration_test/native_document_test.dart
flutter test -d "设备编号" integration_test/deepseek_storage_test.dart
```

本地 MNN 运行时只随 ARM64 APK 打包。使用 x86_64 调试包时会跳过 MNN 加载。可在[构建说明](PROCESSING.md#构建与运行)查看 16 KB 原生库的来源和重建方法。

## 常见问题

<details>
  <summary><strong>必须配置 AI 才能使用吗？</strong></summary>
  <p>不需要。纯手工录入可以完成从订单、发票关联到材料导出的全部流程。</p>
</details>

<details>
  <summary><strong>ReceiptTamer 会自动上传订单或发票吗？</strong></summary>
  <p>添加附件或系统分享只会生成草稿。助手点击发送后，模型可按需接收原图、提取文字、上下文和账本查询结果。手动表单的云端识别另行确认文字或图片许可。</p>
</details>

<details>
  <summary><strong>多页 PDF 是一张发票还是多张发票？</strong></summary>
  <p>同一张发票跨多页时，可保留完整原件。一个文件含有多张不同发票时，请按发票拆分再录入。多页扫描件可拆成单页识别，或手工核对后保存。</p>
</details>

<details>
  <summary><strong>备份可以迁移全部设置吗？</strong></summary>
  <p>备份面向报销数据，包含数据库和订单/发票附件，不包含 API key、模型、应用偏好、日志和已导出的材料。</p>
</details>

## 反馈

遇到问题或希望提出功能建议，请前往 [GitHub Issues](https://github.com/AccAutomaton/ReceiptTamer/issues)。提交问题时请先移除截图、发票和日志中的个人或公司敏感信息。

AI/OCR 结果可能存在误差，请在保存和报销前核对关键字段。
