<div align="center">
  <img src="assets/icon.png" width="104" alt="ReceiptTamer 应用图标">
  <h1>ReceiptTamer</h1>
  <p>把餐饮订单与电子发票，整理成一套可交付的报销材料。</p>
  <p>
    <img src="https://img.shields.io/badge/version-1.0.0-2B716C" alt="Version 1.0.0">
    <img src="https://img.shields.io/badge/platform-Android%207.0%2B-2B716C" alt="Android 7.0+">
    <img src="https://img.shields.io/badge/architecture-arm64--v8a-52686A" alt="arm64-v8a">
    <img src="https://img.shields.io/badge/Flutter-3.50-52686A" alt="Flutter 3.50">
  </p>
</div>

ReceiptTamer 是一款面向个人餐饮、外卖报销场景的 Android 资料整理工具。它把订单截图、电子发票、订单—发票关联和报销材料生成整合为一条完整流程，一次可生成用餐证明 PDF、发票合集 PDF 与用餐明细 XLSX。

无需注册 ReceiptTamer 账号。手工录入、查找、关联和导出可离线完成。需要识别时，可选本地模型或配置云端模型，保存前可逐项核对。

## 应用截图

下列截图展示已发布的 v1.0.0，使用虚构演示数据。当前开发版的界面与入口变化见下文。

<table>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/01-home-workbench.png" width="230" alt="ReceiptTamer 首页工作台"><br><sub>首页工作台</sub></td>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/02-order-ledger.png" width="230" alt="ReceiptTamer 订单列表"><br><sub>订单连续账页</sub></td>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/03-invoice-ledger.png" width="230" alt="ReceiptTamer 发票列表"><br><sub>发票连续账页</sub></td>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/04-unlinked-orders.png" width="230" alt="ReceiptTamer 待关联发票订单"><br><sub>待关联发票订单</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/05-reimbursement-selection.png" width="230" alt="ReceiptTamer 报销范围选择"><br><sub>按订单选择报销范围</sub></td>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/06-export-options.png" width="230" alt="ReceiptTamer 导出选项"><br><sub>三类材料与导出选项</sub></td>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/07-export-result.png" width="230" alt="ReceiptTamer 导出完成页"><br><sub>材料生成与分享</sub></td>
    <td align="center"><img src="https://raw.githubusercontent.com/AccAutomaton/ReceiptTamer/v1.0.0/docs/screenshots/08-settings.png" width="230" alt="ReceiptTamer 设置页"><br><sub>模型、数据与应用设置</sub></td>
  </tr>
</table>

## 从截图到报销材料

1. **导入订单**：从相册、相机或 Android 分享菜单加入外卖订单截图。
2. **录入并核对**：手工填写，或用本地/云端模型提取店铺、金额、日期、餐时和订单号。
3. **导入发票**：保存发票图片或 PDF，并录入发票号码、开票日期、价税合计和销售方。
4. **建立关联**：一张发票可关联多笔订单，每笔订单最多归属一张发票。
5. **选择报销范围**：既可按订单选择，也可按发票选择；筛选不会悄悄丢掉范围外的已选项。
6. **生成与交付**：一次生成三类材料，逐项打开、预览、分享、重试，或按需打包 ZIP。

## 核心能力

### 订单与发票管理

- 按业务日期组织连续月份账页，支持搜索、今日/月度筛选和关联状态筛选。
- 首页集中展示订单、发票、待关联订单和最近收录记录。
- 发票支持图片与 PDF 附件，并可关联一笔或多笔订单。
- “待关联发票订单”按店铺汇总未关联订单，可批量选择后直接新建发票并写入关联。
- 跨发票转移订单时，会展示原发票、目标发票、受影响订单和金额，并要求二次确认。
- 保存前按附件内容、订单号/发票号，以及商家或销售方＋日期＋金额分级提示重复记录；应用不会未经确认自动删除数据。

### 三种录入方式

| 方式 | 数据处理 | 适合场景 |
|---|---|---|
| 纯手工 | 不调用识别模型 | 不想配置模型，或只需录入少量资料 |
| 本地模型 | RapidOCR 在设备上提取文字，Qwen3.5-0.8B 通过 MNN 在本机结构化 | 优先考虑隐私、离线使用，可接受首次下载/导入模型 |
| 云端模型 | 默认 `deepseek-flash`，连接后显示供应商返回的模型名称，可选其他模型和兼容服务 | 接受云端处理与服务商费用，可单独授权直接识别图片 |

### 助手与模型供应商

底部导航依次为首页、订单、助手、发票、报销。通用新增移到首页齿轮左侧，仍可接着处理分享资料、添加订单或发票。

- 进入「助手 → 模型供应商」或「设置 → 模型管理」。可手动填写模型 ID，连接后也能从可用模型列表中切换。
- 使用 DeepSeek 时打开 [DeepSeek 官方密钥页](https://platform.deepseek.com/api_keys)。用浏览器登录并创建专用 API Key，返回应用选择「粘贴并连接」或手动输入。验证只查询模型和账户余额，应用不会读取登录密码。
- 可在助手里连续输入「本月未关联的有哪些」「只看第一家」「打开第二笔」。常用查询和结果引用由本机处理。点按结果才会打开原记录。普通聊天可附带最近最多 6 轮普通问答。复杂查询可单独授权本轮只读工具，最多 4 次模型请求。
- 选择多份图片或 PDF 后，直接点识别可在本机预览、查重、核对字段和单开或合开组合。也能输入「只查重」。文件不会因添加而上传。可按份选择模型提取，保留原有手工页。
- 核对完成后，可确认保存合格单据及所选关联。重复项和缺失字段的单据留在草稿。可从操作历史撤销单项或整批、重做，或长按消息和输入 `/rewind` 选择回退范围。恢复期为 30 天，后续手工修改会阻止冲突的回退。已发出的模型请求和已导出的材料不受影响。
- 离开核对页后可在助手待办中继续处理或删除批次。进度通知默认关闭。在助手里开启后，可从通知返回或停止处理。Android 16 及以上可请求实时显示多份文件的处理进度，实际形式由系统决定。普通聊天使用常规通知。
- 进入「助手 → 操作历史 → 自动保存与关联」。两项授权默认关闭。开启「以后发附件就保存」后，新发附件中的清晰单据可直接入库。输入「先看看」或「只查重」可跳过本轮自动保存，含糊的要求仍需核对。
- 按店授权独立生效。可查看每张历史发票对应的订单、核实店铺、撤销核实和清空学习记录。历史不足、配送费未知、有多种组合或订单被多张发票占用时，由用户选择。已保存单据可在助手待办中补充关联。
- 连接成功后，订单和发票识别自动使用所选模型。支持图片的模型直接接收原图，纯文本模型和 PDF 只发送本机提取的文字。文字和图片首次上传分别确认。选择「断开连接 → 仅撤销上传授权」可重置授权并保留连接。断开后恢复原本的本地识别选择。
- 选择「自定义（OpenAI 兼容）」时，填写 HTTPS 基础地址、模型 ID 和对应服务的 API Key。接口需支持 `/models` 和 `/chat/completions`。切换地址需重新输入密钥。助手查账工具、图片输入需所选模型支持。
- 仅 DeepSeek 官方连接显示账户余额。本机用量按当前连接统计今日和本月的请求，仅对默认官方模型按[官方价格](https://api-docs.deepseek.com/zh-cn/quick_start/pricing/)估算已确认的费用。未确认的请求单列，完整账单以平台为准。
- 旧云端配置默认停用，只有已选用 DeepSeek 官方端点的密钥可以经确认复用。可删除旧连接。断开会移除本机密钥，在官网才能撤销已签发的密钥。

可识别字段包括：

- 订单：店铺名称、实付金额、下单时间、订单号，并根据时间辅助归类早餐、午餐或晚餐。
- 发票：发票号码、开票日期、价税合计、销售方名称。

所有字段都可以手工修改。发票图片和文本型 PDF 可用于识别；扫描件或图片型 PDF 目前可以保存、预览和导出，但不支持直接 OCR 识别。

### 一票多单与金额分配

一张发票可以对应多笔订单，但一笔订单只能归属一张发票。导出时，ReceiptTamer 会按关联订单金额比例分配发票金额，并保证各笔分配额的汇总与发票总额一致。

用餐证明会为一票多单明确显示“本单分配额 / 整票额”。即使只从某笔订单发起快捷导出，金额分配仍以该发票的全部关联订单为基数，避免不同入口产生不同结果。

### 三类报销材料

| 材料 | 格式与内容 |
|---|---|
| 用餐证明 | A4 PDF，每页以 2×2 排列四张订单截图，标注日期、餐时和金额 |
| 发票合集 | A4 PDF，每页两张发票；图片自动适配方向，PDF 附件取首页渲染后合并，可附备注和关联订单时间 |
| 用餐明细 | XLSX，按日期及早餐/午餐/晚餐汇总订单实付、发票分配额和总计 |

生成前会检查全部所选附件是否存在且非空；如果后续图片解码或 PDF 渲染失败，对应材料会明确标记失败并可按原选择重试。多种材料一起生成时，每一项都独立记录成功或失败；成功项可打开、预览或分享。

## 数据、隐私与备份

### 本地优先

- 无需账号，订单、发票、关联关系和原始附件默认存放在应用沙箱。
- 连接模型供应商本身不会上传单据。首次上传文字或图片会分别征求同意。
- Android Keystore 保护用于加密 API Key 的密钥。凭据、会话、用量和授权均不进入应用备份。
- 应用未集成广告、行为分析或推送 SDK。
- 网络用于检查更新、下载可选本地模型、验证和刷新连接，以及用户确认的云端请求。

生成材料、备份和手动导出的日志包位于公共下载目录，因此卸载应用后这些文件不会被系统自动删除：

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

备份包只包含有效的订单、发票、关联关系、引用的原件和清单。支持旧版备份。还原会使旧的助手操作历史和回退点失效。

```text
backup.zip
├── manifest.json
├── database/receipt_tamer.db
├── images/
└── pdfs/
```

备份不包含云端 API key、本地模型、应用偏好、日志、缓存或已经导出的报销材料。

ReceiptTamer 会校验 ZIP 结构、清单计数、SQLite 完整性、外键、数据库版本、必需表列和附件完整性。你可以选择：

- **覆盖还原**：经过隔离暂存、完整复验和原子替换后，用备份数据替换当前数据。
- **增量还原**：保留当前数据，按记录指纹跳过已导入内容；关系冲突保留现有关系并给出警告。

## 安装与使用要求

当前正式产物仅支持：

- Android 7.0（API 24）及以上。
- 64 位 ARM 设备（`arm64-v8a`）。
- 简体中文界面。

前往 [GitHub Releases](https://github.com/AccAutomaton/ReceiptTamer/releases) 下载最新的 `app-release.apk`。首次侧载 APK 时，Android 可能要求你允许当前文件管理器或浏览器安装未知应用；请只从本仓库的 Release 页面下载安装包。

应用支持跟随系统浅色/暗色主题、edge-to-edge 系统栏、文字缩放和减少动态效果设置。

## 技术实现

ReceiptTamer 使用分层的 Flutter/Android 架构：

```text
Flutter UI + GoRouter
        ↓
Riverpod Notifier
        ↓
Repository + 业务 Service
   ├─ SQLite / 本地附件
   ├─ PDF、XLSX、备份与归档
   ├─ MethodChannel → Kotlin/C++ → RapidOCR / MNN
   └─ DeepSeekAdapter → DeepSeek 或自定义兼容 API（由用户主动连接并授权）
```

主要技术：

- Flutter 3.50、Dart 3.14、Material 3、GoRouter。
- Riverpod 3、Freezed、JSON Serializable。
- SQLite / sqflite，当前数据库版本为 3。
- Syncfusion PDF、XlsIO 与 DatePicker 用于材料生成和日期选择。
- pdfrx / PDFium 用于发票 PDF 预览、渲染和字体兜底。
- RapidOcrAndroidOnnx / ONNX Runtime、MNN、Qwen3.5-0.8B。
- Kotlin、C++、JNI 与 Flutter MethodChannel 负责 Android 原生桥接。
- Android 10+ 通过 MediaStore 保存公共下载文件。

### 项目结构

```text
lib/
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

运行测试：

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
  <p>不会。连接成功后，表单识别仍需取得对应的文字或图片上传授权。助手的聊天只发送确认过的文字，添加附件本身不会触发上传。</p>
</details>

<details>
  <summary><strong>为什么扫描版 PDF 发票无法识别？</strong></summary>
  <p>当前 PDF 识别只支持可以提取文字的文本型 PDF。扫描版或图片型 PDF 仍可保存、预览、关联和导出；如需识别，可先将发票作为图片导入。</p>
</details>

<details>
  <summary><strong>备份可以迁移全部设置吗？</strong></summary>
  <p>备份面向报销数据，包含数据库和订单/发票附件，不包含 API key、模型、应用偏好、日志和已导出的材料。</p>
</details>

## 反馈

遇到问题或希望提出功能建议，请前往 [GitHub Issues](https://github.com/AccAutomaton/ReceiptTamer/issues)。提交问题时请先移除截图、发票和日志中的个人或公司敏感信息。

AI/OCR 结果可能存在误差，请在保存和报销前核对关键字段。
