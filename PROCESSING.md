## 项目简介

本项目是一个用于存储餐饮发票报销单据以及记录导出的APP，主要功能：

1. **订单管理**：从手机相册中选择外卖订单截图，存储到数据库中
2. **AI 识别**　用户可选纯手工、本地 MNN 或已配置的云端模型，识别订单截图中的店铺名称、实付款、下单时间、订单号等信息。
3. **发票管理**：选择图片或PDF作为发票存储，关联对应的外卖订单
4. **发票 AI 识别**：识别发票的发票号码、开票日期、价税合计金额
5. **数据导出**：导出报销材料（用餐证明PDF、发票PDF、用餐明细Excel）

所有 AI/OCR 识别字段均可由用户自行修正。

---

## 功能模块

| 功能模块      | 状态 | 说明                                                      |
|-----------|----|---------------------------------------------------------|
| 项目基础架构    | ✅  | 依赖包、入口配置、Material 3 主题、路由、数据库                           |
| 数据层       | ✅  | Order/Invoice/OcrResult/InvoiceOrderRelation 模型、仓库层、服务层 |
| 状态管理      | ✅  | Riverpod 3 Notifier / NotifierProvider（订单、发票、识别与导出） |
| UI组件库     | ✅  | `AppCard`、按钮、字段与状态标签使用不透明分组、低对比填充与独立的操作色；`AppNotice` 将成功、警告、错误、信息及联动反馈统一为状态栏下方的玻璃通知；顶栏、导航、Sheet 与 Dialog 仅在需要区分悬浮层级时使用有界模糊与边缘高光 |
| 主界面与导航 | ✅ | 跟随系统浅暗色与减少动态效果设置，使用 MiSans、Noto Sans SC 和五栏悬浮导航。助手居中，新增位于首页齿轮左侧。保留原有月账页与手工流程 |
| 订单管理      | ✅  | “订单列表”使用透明顶栏，筛选条紧接标题区、左缘与标题及账页的 16dp 边线对齐，并以透明背景固定在滚动视口上方；搜索、今日和月份条件持续显示为可清除标签；展示、排序、筛选、搜索及统计统一使用业务日期；保存前按附件哈希、订单号及商家+日期+金额分级提示重复记录 |
| 发票管理      | ✅  | “发票列表”沿用连续月份账页与固定筛选条，搜索、今日和月份条件持续显示为可清除标签；展示、排序、筛选、搜索及统计统一使用业务日期；保存前按附件哈希、发票号及销售方+日期+金额分级提示重复记录 |
| 发票-订单关联   | ✅  | 一对多关系（一张发票关联多个订单）；发票新增、更新、删除与显式关联变更在同一 SQLite 事务提交，任一写入失败整体回滚；已归属其他发票的订单禁止普通勾选，仅能通过“转移关联”查看原发票→目标发票、受影响订单与金额并二次确认 |
| 用餐证明导出    | ✅  | PDF 格式、订单截图 2×2 排版；一票多单始终显示本单分配额/整票额，快捷导出也以该发票的全部关联订单为分摊基数；筛选后保留隐藏选择并计入统计，生成前校验全部截图存在且非空，自动保存到 Download/ReceiptTamer |
| 发票导出      | ✅  | PDF 格式、2 张/页、PDFium 位图化渲染、字体兜底、自动旋转；缺字事件通过 PDFium 工作队列同步，不为每个正常 PDF 固定等待；筛选后保留隐藏选择，附件预检阻止空白成功文件，标签可输出备注与关联订单时间，自动保存到 Download/ReceiptTamer |
| 用餐明细导出    | ✅  | Excel格式、按日期/餐时分类、金额分摊、汇总行、自动保存到Download/ReceiptTamer；完整报销生成后与两类 PDF 一并进入逐项结果页 |
| 发票金额分摊    | ✅  | 按订单金额比例分摊、精确无舍入误差                                       |
| 首页工作台    | ✅  | “待关联订单”集中展示笔数和店铺数，两个总数可直达对应账页；最近订单按 `createdAt` 展示最新 10 条 |
| 完整报销流程  | ✅  | 常驻分段条直接切换按订单或按发票导出，顶部规则菜单可查看联动规则并更换依据。无记录时可直接添加，有日期筛选而无匹配时可恢复全部日期。日期筛选、清除日期和手动刷新保留完整选择，并持续披露筛选范围外已选数量；全选/反选仅作用当前可见项；三类材料生成期间冻结参数并拦截返回，完成页逐项显示结果、打开/预览/分享/重试，支持分享全部与按需 ZIP |
| 待关联发票订单 | ✅  | 原“开票助手”的用户可见名称；默认全部日期，按店铺聚合尚未关联发票的订单，并可批量预选订单新建发票及写入关联 |
| 分享功能      | ✅  | 图片/PDF 分享导入支持“稍后处理”保留当前待办，另设需确认的“放弃全部”；导出结果支持单项分享、分享全部和可选 ZIP |
| PDF预览     | ✅  | 详情与编辑页用 pdfrx 显示第一页，点击打开完整 PDFium 预览、分享 |
| 设置        | ✅  | 从主导航移出，由首页齿轮进入；整合模型、存储、清理、备份、隐私、开源、版本、更新与应用信息 |
| 数据清理      | ✅  | 订单/发票清理只允许直选当前筛选可见项；关联带入范围外记录时单独列出数量与原始明细并计入完整金额；实际删除期间明确拦截返回，完成结果确认后再离开 |
| OCR引擎     | ✅  | RapidOcrAndroidOnnx；取消识别会使当前请求失效，迟到结果不得回填表单 |
| LLM 推理 | ✅ | 纯手工、本地 MNN 和云端模型三种方式。连接、表单文字识别、原图识别和聊天的授权独立 |
| 助手 | ✅ | 离线查询与多轮引用、本地识别和查重、合开与单开预览、独立授权的模型工具和文字对话 |
| 助手待办与进度 | ✅ | 本机批次队列、停止和恢复，按需启用 Android 进度通知和 Live Updates |
| OCR + LLM 识别 | ✅  | 本地 OCR 文本提取 + LLM 结构化；多模态云端模型可直接识别图片       |
| 应用更新      | ✅  | 基于 GitHub Release 的检查更新与下载安装；优先使用 github.akams.cn 提供的镜像节点，连续失败 3 次后回退 GitHub 官方源；确认目标版本已安装后及时清理临时 APK，退出安装器则保留供重试 |
| 数据备份与还原  | ✅  | ZIP、SQLite、清单计数、外键、表结构和附件严格校验；版本 1 隔离迁移；覆盖还原具备崩溃安全提交边界，增量还原幂等并告警关系冲突；运行期间禁止关闭对话框，备份自动保存到 Download/ReceiptTamer |

---

## 项目结构

```
lib/
├── main.dart                      # 应用入口
├── app.dart                       # 根组件
├── core/
│   ├── constants/
│   │   └── app_constants.dart     # 常量定义
│   ├── models/
│   │   └── ledger_month_summary.dart # 数据层只读月份汇总（非持久化模型）
│   ├── theme/
│   │   ├── app_theme.dart         # Material 3 浅色/暗色主题
│   │   ├── app_system_ui.dart     # edge-to-edge 系统栏与浅暗图标策略
│   │   └── app_design_tokens.dart # 色板、字体、圆角、动效和玻璃表面 token
│   └── utils/
│       └── date_formatter.dart    # 日期格式化
├── data/
│   ├── models/
│   │   ├── order.dart             # 订单模型
│   │   ├── invoice.dart           # 发票模型
│   │   ├── ocr_result.dart        # OCR结果模型
│   │   ├── ocr_text_block.dart    # OCR文本块模型
│   │   ├── invoice_order_relation.dart  # 发票-订单关联模型
│   │   ├── daily_meal_details.dart      # 每日用餐明细模型
│   │   ├── meal_proof_item.dart         # 用餐证明项模型
│   │   ├── app_version.dart             # 应用版本模型
│   │   └── backup_metadata.dart         # 备份元数据模型
│   ├── repositories/
│   │   ├── order_repository.dart
│   │   └── invoice_repository.dart
│   ├── datasources/database/
│   │   ├── database_helper.dart
│   │   ├── order_table.dart
│   │   ├── invoice_table.dart
│   │   └── invoice_order_relation_table.dart  # 发票-订单关联表
│   └── services/
│       ├── image_service.dart           # 图片管理
│       ├── file_service.dart            # 文件管理
│       ├── ocr_service.dart             # OCR服务接口
│       ├── llm_service.dart             # LLM服务接口
│       ├── pdf_service.dart             # PDF处理服务
│       ├── invoice_export_service.dart   # 发票PDF导出
│       ├── meal_proof_export_service.dart # 用餐证明PDF导出
│       ├── meal_details_export_service.dart # 用餐明细Excel导出
│       ├── invoice_proration_util.dart   # 发票金额分摊工具
│       ├── update_service.dart          # 应用更新服务
│       ├── deepseek_account.dart        # 连接、加密凭据迁移和断开
│       ├── deepseek_adapter.dart        # 模型供应商验证、用量和推理请求
│       ├── deepseek_usage.dart          # 按连接统计本机用量及估算费用
│       ├── backup_service.dart          # 备份服务
│       └── cleanup_service.dart         # 数据清理服务
├── application/assistant/                # 草稿、附件交接、对话请求和取消
├── presentation/
│   ├── providers/
│   │   ├── order_provider.dart
│   │   ├── invoice_provider.dart
│   │   ├── ocr_provider.dart
│   │   ├── export_provider.dart           # 按订单导出的选择与同票联动状态
│   │   ├── invoice_export_provider.dart   # 按发票导出的选择状态
│   │   ├── invoice_assistant_provider.dart
│   │   ├── home_overview_provider.dart      # 首页统计与最近订单只读投影
│   │   ├── reimbursement_provider.dart      # 旧日期闭包子路由的进程内兼容状态
│   │   └── cleanup_provider.dart        # 清理状态管理
│   ├── screens/
│   │   ├── assistant/                      # 助手、会话和本地附件
│   │   ├── home/home_screen.dart
│   │   ├── orders/
│   │   │   ├── orders_screen.dart
│   │   │   ├── order_detail_screen.dart
│   │   │   ├── order_edit_screen.dart
│   │   │   └── invoice_selector_screen.dart  # 发票选择器
│   │   ├── invoices/
│   │   │   ├── invoices_screen.dart
│   │   │   ├── invoice_detail_screen.dart
│   │   │   ├── invoice_edit_screen.dart
│   │   │   └── order_selector_screen.dart    # 订单选择器
│   │   ├── export/
│   │   │   ├── reimbursement_screen.dart     # 双依据报销选择账页与导出记录入口
│   │   │   ├── reimbursement_check_screen.dart # 旧日期范围检查兼容页面
│   │   │   ├── export_screen.dart            # 旧发票选择兼容页面
│   │   │   ├── export_options_screen.dart    # 报销材料导出选项
│   │   │   ├── order_export_screen.dart
│   │   │   ├── meal_proof_order_select_screen.dart
│   │   │   ├── invoice_quick_select_screen.dart
│   │   │   └── saved_files_screen.dart       # 已保存文件
│   │   ├── invoice_assistant/
│   │   │   └── invoice_assistant_screen.dart
│   │   ├── share/
│   │   │   └── share_target_screen.dart
│   │   ├── settings/
│   │   │   ├── settings_screen.dart
│   │   │   ├── model_management_screen.dart
│   │   │   ├── storage_management_screen.dart
│   │   │   ├── release_history_screen.dart
│   │   │   ├── info_screen.dart
│   │   │   └── data_cleanup_screen.dart       # 清理模式选择页面
│   │   └── cleanup/
│   │       ├── cleanup_screen.dart        # 清理筛选、关联明细与二次确认
│   │       ├── order_cleanup_screen.dart  # 订单清理页面
│   │       └── invoice_cleanup_screen.dart # 发票清理页面
│   └── widgets/
│       ├── common/                 # 通用组件
│       │   ├── app_button.dart
│       │   ├── app_card.dart
│       │   ├── app_notice.dart      # 顶部统一临时反馈纸签
│       │   ├── app_text_field.dart
│       │   ├── empty_state.dart
│       │   ├── glass_surface.dart
│       │   ├── glass_navigation_bar.dart
│       │   ├── glass_alert_dialog.dart
│       │   ├── glass_bottom_sheet.dart
│       │   ├── liquid_glass_background.dart
│       │   ├── ledger_month_sheet.dart       # 连续月账纸页与扁平账行
│       │   ├── scroll_edge_fog.dart           # 滚动视口上下雾边
│       │   ├── date_range_picker.dart        # 日区间和月区间
│       │   └── storage_ring_chart.dart
│       ├── order/                  # 订单相关组件
│       │   ├── order_ledger_row.dart
│       │   ├── order_card.dart
│       │   ├── order_image_preview.dart
│       │   ├── invoice_selector_card.dart
│       │   ├── month_group.dart
│       │   ├── month_section_header.dart
│       │   └── month_fast_scroll_bar.dart
│       ├── invoice/                # 发票相关组件
│       │   ├── invoice_ledger_row.dart
│       │   ├── invoice_card.dart
│       │   ├── invoice_image_preview.dart
│       │   ├── order_selector_card.dart
│       │   ├── invoice_month_group.dart
│       │   └── invoice_month_section_header.dart
│       ├── settings/               # 设置相关组件
│       │   └── backup_dialog.dart  # 备份对话框
│       └── main_shell.dart         # 主导航外壳
└── router/
    └── app_router.dart

assets/
└── docs/
    ├── privacy_policy.md          # 隐私政策 Markdown 文档
    └── open_source.md             # 开源信息 Markdown 文档

.local/                              # 仅本机，Git 忽略
├── PLAN.md                          # 当前重构计划和开工审查
├── design/                          # 设计脚本的输入与输出
├── performance/                     # 本地性能采样
├── screenshots/                     # v1.0.0 截图的本地副本
└── superpowers/                     # 历史设计与计划

android/app/src/main/
├── cpp/
│   ├── CMakeLists.txt              # NDK编译配置
│   ├── mnn-jni.cpp                 # MNN JNI绑定代码
│   └── mnn_llm.hpp                 # MNN LLM接口定义
├── jniLibs/arm64-v8a/
│   ├── libMNN.so                   # MNN核心库
│   ├── libMNN_Express.so           # MNN Expression库
│   ├── libllm.so                   # MNN LLM推理库
│   └── libc++_shared.so            # C++运行时
├── kotlin/.../
│   ├── MainActivity.kt             # Flutter MethodChannel处理
│   ├── MnnEngine.kt                # MNN LLM引擎封装
│   └── DownloadHelper.kt           # 下载目录文件保存工具
└── libs/
    └── OcrLibrary-1.3.0-release.aar # OCR库 (含内置模型)

filesDir/
└── qwen3.5-0.8b/                   # 用户下载或导入的 Qwen3.5-0.8B MNN 模型
    ├── llm_config.json             # 模型配置
    ├── llm.mnn                     # 模型结构
    ├── llm.mnn.weight              # 模型权重
    └── tokenizer.txt               # 分词器

package.json                        # 设计渲染脚本与锁定的 playwright-core 依赖
pnpm-lock.yaml                      # Node.js 设计工具依赖锁文件

tools/
├── generate_icons.py               # 从SVG生成各分辨率PNG图标
├── render_design_boards.cjs        # 确定性渲染历史墨色画板
├── render_fresh_design.cjs         # 渲染晨雾视觉探索稿
├── generate_hybrid_design_boards.cjs
├── render_hybrid_design.cjs
├── render_morning_ledger_mid_bold.cjs # 渲染已否决的连续归档页候选
├── generate_morning_ledger_relief_island_preview.cjs
├── render_morning_ledger_relief_island.cjs # 渲染实体层与悬浮岛候选画板
├── render_reimbursement_binding_preview.cjs # 渲染“报销装订轨”整体画板
└── render_reimbursement_export_mode_preview.cjs # 渲染报销双依据选择画板
```

---

## 主界面、视觉与性能边界

### 页面内容与功能基线

- 界面基于 Flutter 实现。设计探索稿仅供本地开发参考。导航、快捷任务、双依据报销选择、连续账页、字体和雾边由业务单元测试、Widget 测试与 Golden 共同约束。
- 主导航按“首页、订单、助手、发票、报销”排列。首页齿轮左侧的新增键打开原有新增面板，可恢复待处理分享资料，添加订单和发票仍使用原录入路由。
- Android BACK 始终由 Flutter 框架先处理，避免多 Navigator 的分支根页错误覆盖主壳返回能力；到达主壳时，第一次只显示顶部“再次返回回到桌面”提示，2 秒内第二次才将应用移到后台。详情页与设置页仍正常逐级返回，切换主导航或离开前台会重置确认窗口。
- “设置”移出主导航，由首页顶栏齿轮进入。模型、存储、数据清理、备份还原、隐私、开源、版本更新、GitHub 和隐藏日志导出能力继续保留。
- 首页空账本直接显示统计和业务入口。“待关联订单”整行可点，显示未关联笔数和店铺数，进入“待关联发票订单”。订单和发票总数可直达各自的列表。用餐证明导出和发票导出各自保留 PDF 文件图标、长按提示与读屏提示。下方“最近订单”按 `createdAt` 展示最新 10 条订单。
- 完整报销进入页面即默认“按订单导出”，也可切换“按发票导出”。日期筛选、清除日期和用户手动刷新只改变当前可见清单，不清除已选；底栏持续显示“已选 N 笔，其中 M 笔不在当前筛选范围内”，筛选外记录继续参与数量、金额、关系和最终导出。全选与反选只作用当前可见项。订单、发票、关系、清理或还原发生实际写入后的 revision 重载仍会保留日期条件并清除需要重新确认的选择，且给加载期操作设置串行边界；最终范围始终由本次勾选确定，不创建持久化报销批次。
- 材料生成页接收显式的发票与订单 ID，默认开启用餐证明 PDF、发票 PDF 和用餐明细 XLSX；生成期间冻结本次参数快照并用 `PopScope` 明确拦截返回。完成后不再直接跳普通目录，而是按三类材料分别展示成功、失败或未选择：成功项可打开、调用系统预览和单项分享，失败项可按原快照单独重试；全部成功项可一次分享，也可按需生成 ZIP 后分享。PDF 生成前继续验证附件存在且非空，保存引用同时保留可打开的本地路径与可分享的 Content URI。
- 订单和发票保存前按需计算附件 SHA-256，不新增持久化字段：内容哈希一致是强提示；订单号/发票号一致展示本次与已有记录对比；商家（销售方）+日期+金额一致仅标记“疑似重复”。选择器使用显式箭头打开详情或选择目标。关联订单按店铺或订单号检索，关联发票按销售方或发票号检索并批量读取已关联数量。双向选择保留日期、关联状态过滤和转移确认，仅展示最新检索结果。窄屏大字号或输入法占用空间时，筛选和合计可随候选滚动。分享导入按文件显示完整名称和类型，点按图片或 PDF 可先全屏核对。大字号或短屏下，导入操作和文件列表一起滚动。当前文件仅在保存成功后出队，直接返回或“稍后处理”都会保留；后续新分享与旧待办合并去重，“放弃全部”必须二次确认。
- 未配置识别方式时，录入页就地比较纯手工、本地模型和云端模型的速度、隐私与成本；从设置返回后若配置完成，可直接继续本次识别。表单按连接分别征求文字和原图上传许可，可由用户在模型管理中撤销。OCR 底层任务不支持物理中止时使用请求代次使取消后的结果失效，旧请求不得更新进度、结果或表单；取消后窗口持续显示“正在安全结束”，直到底层任务返回，并明确提示已发出的云端请求仍可能产生费用。

### 视觉系统

- 使用社区组件库 `flutter_miuix 1.4.0`，由 `HyperTheme` 将系统明暗、字体粗细、MiSans、Noto Sans SC 和应用语义色映射至 `MiuixTheme`。同一主题覆盖页面、导航和路由浮层。底栏由 Miuix 处理指示器与滑动，背后使用胶囊内的实时模糊，避免全屏逐帧截图。
- 常用控件在 `lib/presentation/hyper` 接入 Miuix 按钮、按压态、列表项、卡片、分隔线、进度指示、圆形勾选和可拖动开关。工具键和选框的点击目标至少为 48dp，保留独立长按、禁用和读屏动作。文字按钮和工具键各有独立的无障碍操作目标。手工表单的标题按字段拆分，空日期也能通过读屏打开，更新后读出当前值。业务图标通过 `HyperIcon` 映射到 OS4 矢量或同一渲染器下的 `HyperSymbols`。首页轮廓、助手星形在导航和工具键共用路径，未关联、无搜索结果和缺失附件等状态按原图形叠加断线。
- 普通输入和搜索用 `MiuixTextField`，通过 `MiuixInputHost` 为 SDK 输入和浮层局部提供本地化。金额过滤、密钥隐私、表单验证和自定义粘贴等使用 `MiuixSurface` 包裹独立编辑内核。下拉选择使用 Miuix 浮层，过长的模型名称改用可滚动面板。核对单据时输入区单独滚动，键盘上方保留确认和取消，极矮空间可整页滚动。
- 确认、搜索和底部操作面板共用 Miuix 玻璃面板。手机竖屏从底部操作，大屏与横屏居中确认。按钮拥挤时分行，正文可滚动。筛选与新增菜单根据内容展开，保留系统返回、遮罩和下拉收起。
- 单日选择使用 Miuix 日历，可手输或用年月滚轮跳转。区间复用其配色、按压和日历布局，可切换起止端、跨页和按年月跳转。日期从 2020 年到今天，允许反选、同日。月份从 2020 年到本月，倒序禁止提交。整月结果覆盖开始月首日和结束月末日。
- 订单与发票的详情页按金额、原件、字段和关联记录组织。单号可一键复制。宽度不够会分行显示完整字段，合开按笔展示日期、餐次、单号和实付。返回详情会重新加载关联数据，损坏的录入时间不会被当成当前时间。
- 手动录入用 `ReceiptEditor` 管理页面布局，实际字段、业务校验和保存由原路由负责。未选文件只显示选择与识别操作，选择后展开原件。餐次直接点选，历史店铺和销售方按原顺序显示次数并支持本地搜索。保存常驻底部，键盘弹出或矮屏时改放顶栏。识别阶段和取消后的费用风险在两种表单中一致显示。
- 原件预览共用 `ReceiptPreview`。图片与 PDF 首页可双指缩放，放大后在预览内拖动，正常大小时纵向拖动滚动页面。缺失文件明确显示，无法渲染 PDF 缩略图时保留打开入口。全屏图片和 PDF 继续按原格式分享。
- 二级页通过 `HyperBar` 使用 Miuix 紧凑标题和圆形玻璃工具键，多操作、长标题及黑底预览单独适配。多选一控件按文字宽度和可用空间使用 Miuix 玻璃分段条或可换行选项，避免截断回退范围和关联条件。
- 功能入口只写操作名称。文件格式、数量、日期、关联状态和用户备注按实际数据展示，避免重复解释标题。上传边界、联动规则、故障原因与不可逆后果必须保留。清理记录时随选择更新关联删除风险。
- 导出选项页的三种材料整行可勾选，格式始终可见，长按或使用读屏可获知内容范围。发票时间、备注和跳过空白日期的设置随材料选择显示，随正文滚动，仅固定导出按钮。
- 浅色页面为 `#F5F5F7`，深色页面为 `#070708`，分组实色为白色与 `#1C1C1E`。正文用 Noto Sans SC，标题与等宽数字用 MiSans。14 及以下字号增加 1 个逻辑像素，14 到 18 之间连续递减，18 起沿用原字号。系统缩放与顶栏上限保留。导出文件的字体和布局独立。
- 金额采用主文字色。点击操作、选中状态使用主题强调色，浅色为 `#0861DF`，深色为 `#87B7FF`。输入框用浅灰或深灰填充，聚焦和错误时显示描边。主操作为胶囊形，分组内容与功能入口使用不同圆角。
- 首页使用 `MiuixScaffold`、可折叠的大标题和玻璃操作键，支持下拉刷新。中央弧表呈现待关联订单数和店铺数，彩色弧长是待关联笔数占订单总数的比例，长按显示已关联笔数和待关联比例。左右总数分别进入订单与发票，两个 PDF 导出入口共用一行。窄屏和大字按可用宽度重排。最近十笔与月账使用同一 `LedgerEntryRow`。餐次图标依据数据生成，缺失时显示单据。日期、餐次、编号、金额和关联状态按原业务口径展示。长店名、完整单号和关联状态可换行，过宽的金额按栏宽缩放。点击和长按动作同时提供给读屏服务。
- 订单和发票共用 `LedgerPage`，搜索和筛选入口固定，标题随列表折叠。横向筛选条停在标题下方，按月分区使用 `LedgerMonthSheet`，每组外角 28dp，月份栏上下保留 14dp。月份在各自的 `SliverMainAxisGroup` 内吸顶，若占据扣除底部控件后半屏以上则随内容滚走。长编号另起整行。右侧月份索引按月份数量居中，拖动显示完整年月，也可用读屏的增减动作切换。跳转按条目权重预定位，再用真实锚点校准。索引和列表共用实时底栏避让高度，兼容三键导航。
- 订单和发票详情用 `ReceiptAmountHeader` 居中显示实付款或发票总额，较长金额在可用宽度内等比缩放。新增和附件菜单共用 `GlassActionTile`，订单用蓝色图标，发票用橙色图标，原件预览和待处理文件用绿色图标。
- 两类快捷 PDF 导出使用连续单据列表。搜索、关联状态和日期筛选在列表顶部，全选与反选作用于当前结果。合计保留筛选外的选择，并标明隐藏数量。点击账行选择，右侧箭头单独进入详情。小屏或大字号时操作区可滚动，避免键盘遮住内容。
- 导出目录可下拉刷新、上移一级或用系统文件管理器打开。点文件名调用系统打开原文件，独立分享按钮传递同一文件 URI。路径可选中复制，目录切换期间忽略旧请求。
- 日期范围报销检查可展开范围外的同票订单。查看不等于确认，必须勾选后才能继续。未关联清单按需加载全部结果，可转入关联或单独导出用餐证明。返回时如账本有修改会重新检查并重置范围外确认。快捷导出时全选和反选只在吸顶后显示局部模糊底色。
- 报销页顶部提供联动规则和导出记录，订单、发票选择独立保留。选中合计、关联数量和下一步浮在导航上方。清空选择只操作当前导出依据，日期范围外的选择计入合计且另行标识。
- 快捷导出与完整报销共用 PDF 备注编辑器。用餐证明与发票的备注相互独立，取消、返回或点空白处关闭后保留原内容。可用“清除”或确认空文本移除备注。
- 设置、模型、存储和清理页面共用可折叠标题及设置分组。设置主页单独提供模型管理和模型供应商快捷入口，点击应用图标的日志导出手势保留。窄屏和大字下检查更新移至版本下方，两个模型入口随宽度改为纵排。长按模型和数据入口可查看管理范围。模型安装状态只显示一次，上传授权与外发内容单独披露。
- 助手页在历史和新对话之间提供模型供应商入口。欢迎页、回复和居中导航共用星形符号，欢迎动效随系统减少动画设置停用。添加单据为主操作，催票和查账快捷项只追加草稿，不会自动发送。附件按文件类型显示图标与完整名称，点击可预览或手工录入。输入框聚焦显示主题色轮廓。
- 主导航使用 `MiuixGlassNavigationBar`，五栏等宽，助手居中。可点击或滑动，松手后切换，取消不切换。重复点击当前分支仍遵循原有行为。两侧边距按屏宽的 6.6% 计算，最小 12dp、最大 32dp，栏宽上限 460dp。常规高度 62dp、底距至少 14dp，360dp 及以下为 60dp、12dp，同时避让底部安全区。触控区至少 48dp，触点高光随手指移动。减少动态效果时关闭高光动画。高对比模式关闭模糊并使用实色。
- 首页与月账内容在导航下方连续滚动。底栏单独在圆角内采样真实内容，采用 7dp 模糊、半透明填充、渐变反光和外阴影。常规模式不绘制固定描边，触摸时仅在指尖附近出现高光。高对比模式保留单层轮廓。列表末尾使用 `GlassNavigationBar.scrollClearance` 留出底栏、安全区与 10dp 间隔，最后一项可完整滚到栏上方。系统手势区使用渐变，避免手势条与文字重叠。报销合计栏或助手输入框与导航之间的间隙单独降低背景字色对比，不覆盖整个底部。
- Android 窗口从原生启动阶段到 Flutter 页面统一使用 edge-to-edge：Android 10+ 走 Flutter/Android 标准路径，Android 8/9 为早期厂商手势导航提供 best-effort 兼容，Android 7.x 保留系统导航栏的安全背景；页面背景延伸到状态栏和受支持的手势导航小白条后方，底部业务控件仍按 `viewPadding`/`SafeArea` 避让。系统栏颜色与分隔线保持透明并关闭 Android 10+ 对比度遮罩，浅色页面使用深色系统图标、暗色及黑底图片预览使用浅色系统图标。小米 HyperOS/MIUI、荣耀 MagicOS、OPPO ColorOS 与 vivo OriginOS/FuntouchOS 共用标准 Android WindowInsets 路径，不依赖不稳定的厂商私有 flag；手势条的最终颜色、形状、是否显示及系统设置仍由 ROM 决定，应用只提供匹配当前页面明暗的外观请求。
- `AppBar` 透明显示连续的页面纸色，标题栏下方不再出现异色横带。`ScrollEdgeFog` 的普通顶/底雾边使用 `Stack`、`IgnorePointer`、实体保护区和线性渐变；订单与发票列表的顶部则使用单个 `dstIn` alpha mask 让账页内容透明淡入，从而保留连续的液态背景且不叠加实色带，刷新指示器和右侧月份索引位于遮罩外，首尾月份始终可见。所有雾边都不使用 `BackdropFilter`；月账在固定顶控件下方淡入，底端保留真实滚动内容。`FloatingOverlayLayout` 把实测底部控件高度交给滚动内容，在末尾预留可滚出的空间。报销合计栏、助手输入框悬浮在完整列表上，输入框增高或调出键盘时重新测量。
- `AppCard`、普通面板和滚动行使用无模糊的实色背景。悬浮导航与操作条使用有界模糊、渐变边缘光和柔和投影。弹层使用更高不透明度，高对比模式改用实色并关闭模糊。背景模糊 sigma 最大 12。
- 短时操作反馈统一使用 `AppNotice`。状态栏下方的 Miuix 玻璃面板用图标和颜色区分成功、警告、错误、信息和联动。保留实时播报、新提示替换旧提示及动作至少 48dp 的点击区域。长消息可滚动，大字下操作可换行，单次通知的动作只会调用一次。长按与点按提示用 `RawTooltip` 管理触发和无障碍语义，使用 `MiuixPlainTooltip` 呈现。

### 数据层查询优化

- `DatabaseHelper` 复用同一个数据库打开 Future，避免冷启动期间并发初始化同一数据库。
- 订单和发票 DAO 保留默认排序、日期过滤、关键词组合及 `limit` / `offset` 边界；账页业务日期统一解析为非空业务日期，缺失或空白时回退 `createdAt`，列表排序、日期筛选、关键词日期搜索、今日/月度查询、月份汇总和金额统计均使用同一表达式，避免 UI 分组与查询结果不一致。另提供按 `createdAt` 排序的最近收录查询和批量按 ID 读取；raw SQL 的 offset-only 请求使用 SQLite 合法的 `LIMIT -1 OFFSET n`。
- 发票—订单关系按最多 500 个 ID 分块批量查询关联 ID 和数量；`order_id` 唯一索引将关系强制为“一张发票可含多笔订单、每笔订单至多一张发票”。首页关联状态、发票月份摘要、订单/发票报销选择及兼容闭包均使用批量 API，避免逐行数据库往返。
- `LedgerMonthSummary`、`HomeOverview`、`ExportState`、`InvoiceExportState` 和兼容的 `ReimbursementState` 都是只读或进程内投影，不写入数据库。订单与发票 UI 仍是长列表虚拟化，不把性能测试中的“40 条一页”声明为产品分页规则。
- `test/performance/ledger_sqlite_performance_test.dart` 使用 1,000 条订单、500 张发票和 36 个月的真实 SQLite 夹具，包含 40 条一页的查询工作负载、月份汇总、连续筛选和分块关系查询；其中“40 条”是 DAO 性能测试参数，不是当前 UI 的分页行为。

### 发布截图与回归资产

- README 的 8 张 Android 截图引用 GitHub 上的 `v1.0.0` 发布标签，本地副本在 `.local/screenshots/`。截图中的业务数据均为虚构演示样本，导出完成页来自三项材料的实际生成结果。
- 根目录 `.local/` 集中存放重构计划、设计稿、性能采样、截图及历史材料，整目录从 Git 排除。设计脚本读写 `.local/design/`，运行时需要本机已有的对应设计源文件。干净检出后的构建、测试和发布不依赖这些资料。应用打包的隐私政策和开源信息仍在 `assets/docs/`。
- 迁移后的首页入口、透明顶栏操作、双列表月份筛选、报销双依据选择与组内粘性月份栏，以本节说明、真实 Flutter、Widget 测试和 Golden 为最终验收标准。
- `test/goldens/baselines/` 中的 22 张真实 Golden 包括 12 张首页（412×915、360×800，浅色与暗色，1.0/1.3/2.0 文本缩放）、4 张主壳组件、3 张关联检查页及 3 张助手页（欢迎页、本机附件和深色大字）。
- `test/goldens/scenarios/manifest.json` 是后续路由截图计划，不代表所有场景已生成；实际可比较 Golden 数量以上述基线文件为准。
- Golden 使用固定时钟、脱敏夹具、仓库字体和减少动态效果设置，不依赖用户数据或远程资源。新增或更新基线前必须人工核对差异，不得在普通修复中无条件执行 `--update-goldens`。
- 真实组件回归覆盖浅暗色提示文字、导航小字和状态标签至少 `4.5:1` 的对比度、`AppIconButton`、首页新增与导航键至少 `48dp` 的命中与语义区域，以及系统减少动态效果下的零时长选择动画。
- SQLite 性能测试与本地 x86_64 profile 报告只验证数据查询或测试流程；临时采样报告不进入 Git。认证 harness 直接使用 `kProfileMode`、`device_info_plus.isPhysicalDevice` 与 `Abi.current()` 核验构建模式、物理设备和实际进程 ABI，并强制采集月份快速滚动帧；调用方不能通过 `dart-define` 自报认证条件。只有中档 ARM64 真机 profile mode 结果才可用于正式性能认证，当前不作该声明。

### 兼容性边界

数据库 v3 沿用既有手工表单、关联逻辑和报销步骤。v1 升级时先清理孤立关联和重复归属，v2 沿用每笔订单至多一张发票的唯一索引。v3 新增仅限本机的账本实例、人工变更序号、助手操作历史和恢复点。使用受管备份迁移，禁止旧版 APK 直接打开新版库。

---

## 数据模型关系

### 发票-订单一对多关系

```
┌─────────────┐                     ┌─────────────┐
│   Invoice   │─────── 1:N ────────>│    Order    │
├─────────────┤                     ├─────────────┤
│ id          │                     │ id          │
│ invoice_num │    一张发票可以      │ shop_name   │
│ total_amount│    关联多个订单      │ amount      │
│ ...         │    但一个订单只能    │ order_date  │
└─────────────┘    关联一张发票      │ meal_time   │
                                    │ ...         │
                                    └─────────────┘
```

- **一张发票** 可关联多个订单
- **一个订单** 只能关联一张发票
- 通过 `invoice_order_relations` 中间表实现
- `order_id` 唯一索引在 SQLite 层强制约束，普通写入、批量写入和恢复数据都不能绕过
- 关联时以事务替换原关系；版本 1 的非法重复数据升级时保留最近更新/收录的发票

### 发票金额分摊算法

当一张发票关联多个订单时，需要将发票金额按比例分摊到各订单：

```
分摊金额 = (订单金额 / 订单总额) × 发票金额
```

若订单合计已经等于发票金额，则无需重新缩放，本单分配额就是该订单实付金额；但它仍属于一票多单，用餐证明必须显示“本单分配额/整票额”，不能退化成只显示整票额。按订单快捷导出只决定输出哪些订单，分摊基数仍取该发票的全部关联订单。

**特点**：
- 保证所有分摊金额之和精确等于发票总额（无舍入误差）
- 按订单ID排序，确定性调整余数
- 每个分摊金额不超过订单实际支付金额
- 用餐证明和用餐明细生成前会再次检测跨发票重复订单，发现异常即停止导出，避免重复计入

---

## 导出功能说明

### 选择与附件完整性

- 用餐证明和发票快捷选择使用持久选择集合：日期、关键词或其他筛选只改变可见记录，隐藏的已选记录仍保留，并继续计入已选数量、总金额和最终传入导出的完整 ID 集合。
- 用餐证明 PDF 在排版前检查每笔订单截图，发票 PDF 在渲染前检查每张发票附件；路径缺失、文件不存在或文件为空时立即终止对应材料，图片解码和 PDF 渲染异常也向上报告，不把空白 PDF 或已生成的部分页当作成功。
- 多种材料一起生成时仍逐项记录成功与失败；进入归档页后会立即以顶部 `AppNotice` 披露本次失败项，避免等到返回上一页才看到错误。

### 用餐证明PDF

生成订单截图汇总文档，用于报销凭证：

- **格式**：A4纸，每页4张订单截图（2×2排版）
- **内容**：日期、餐时、实付金额、发票金额、订单截图
- **排序**：按日期升序，同日期按早餐→午餐→晚餐排序
- **金额**：单订单发票显示整票额；一票多单始终显示“本单分配额/整票额”，即使订单合计恰好等于发票额也不省略前者；按订单快捷导出只输出已选订单，但使用该发票全部关联订单计算分配额
- **附件预检**：所有所选订单截图必须存在且非空，任何一项不可用即停止本次用餐证明生成

### 发票PDF

生成发票图片/PDF汇总文档：

- **格式**：A4纸，每页2张发票
- **内容**：发票图片（自动旋转为横向）、统一备注与关联订单时间标签
- **标签选项**：备注和关联订单时间可分别启用；时间标签包含订单日期与餐时，长备注按字符边界换行并使用不透明底色，避免覆盖后难以辨认
- **支持**：图片格式（自动旋转）、PDF格式（PDFium渲染首页后位图化嵌入）
- **字体兜底**：PDFium渲染时优先使用PDF嵌入字体；对声明但未嵌入的常见发票字体会按单张PDF受控预加载兜底字体，随后继续处理 pdfrx/PDFium 报告的缺失字体，将宋体/印刷体标题/Courier New/Arial等映射到 Noto Serif SC、Courier Prime、Arimo 等可随App分发的字体；正式楷体标题仍使用 LXGW ZhenKai GB。缺字收集通过同一 PDFium 工作队列的完成屏障确认，正常 PDF 不再逐张等待固定超时；批量诊断日志记录静态兜底文档/字体数、动态缺字事件/字体数与字体加载耗时
- **附件预检**：所有所选发票附件必须存在且非空，任何一项不可用或无法解码/渲染即停止本次发票 PDF 生成

### 用餐明细Excel

生成每日用餐明细表格：

| 日期 | 早餐实付 | 早餐发票 | 午餐实付 | 午餐发票 | 晚餐实付 | 晚餐发票 | 实付总额 | 发票总额 |
|------|---------|---------|---------|---------|---------|---------|---------|---------|
| 2026年03月20日 | 15.00 | 15.00 | 25.00 | 25.00 | 0.00 | 0.00 | 40.00 | 40.00 |
| 总计 | ... | ... | ... | ... | ... | ... | ... | ... |

- **分组**：按日期、餐时分类
- **金额**：支持发票金额分摊
- **选项**：可忽略无用餐记录的日期

---

## 数据清理说明

- 订单与发票清理的直选集合只包含当前筛选结果中可见且由用户明确勾选的记录；日期或清理模式变化会清除旧选择与级联结果，进入或切换清理入口时级联开关恢复为关闭。
- 开启级联后，服务只从直选根记录计算一次关联删除范围。筛选范围外被级联带入的记录不会混入直选列表，在独立分组中只读列出原单名称、日期、编号与金额，确认前单独披露范围外数量并计入完整删除数量与金额。日期、选择和关联范围重新计算期间不能确认删除。
- 清理先在同一个 SQLite transaction 内按既有一跳规则收集精确级联范围与附件引用，再统一删除关系、订单和发票；只有数据库提交成功后才永久删除附件。数据库失败会完整回滚且不触碰附件，提交后的附件删除失败只保留安全的孤儿文件，并在结果中明确告警，不把已完成的数据删除误报为整体失败。
- 删除完成与删除后的列表刷新是两个结果：数据已经删除但刷新失败时保留真实删除结果并显示可重试警告，重试只刷新页面，不会再次执行删除。
- 删除最后一条可见记录后，结果面板保持不可通过返回键或点按外部关闭，用户确认结果后才离开清理页。

---

## 文件存储说明

### 自动保存目录

导出的报销材料、备份数据会自动保存到系统的公共下载目录，并按日期分类：

```
/storage/emulated/0/Download/ReceiptTamer/
├── materials/                    # 报销材料
│   └── YYYYMMDD/                 # 按日期分类
│       ├── 用餐证明_YYYYMMDD_HHMM.pdf
│       ├── 发票_YYYYMMDD_HHMM.pdf
│       └── 用餐明细_YYYYMMDD_HHMM.xlsx
└── backup/                       # 备份数据
    └── YYYYMMDD/                 # 按日期分类
        └── ReceiptTamer_Backup_YYYY-MM-DD.zip
```

### 存储策略

| Android 版本 | 存储方式 | 权限需求 |
|-------------|---------|---------|
| Android 10+ | MediaStore API | 无需权限 |
| Android 9及以下 | 传统文件操作 | WRITE_EXTERNAL_STORAGE |

### 保存的文件类型

| 文件类型 | 文件名格式 | 保存位置 |
|---------|-----------|---------|
| 用餐证明PDF | `用餐证明_YYYYMMDD_HHMM.pdf` | `materials/YYYYMMDD/` |
| 发票PDF | `发票_YYYYMMDD_HHMM.pdf` | `materials/YYYYMMDD/` |
| 用餐明细Excel | `用餐明细_YYYYMMDD_HHMM.xlsx` | `materials/YYYYMMDD/` |
| 备份文件 | `ReceiptTamer_Backup_YYYY-MM-DD.zip` | `backup/YYYYMMDD/` |

**特点**：
- 文件按日期自动分类存储
- Android 10+ 的归档列表按 `MediaStore.RELATIVE_PATH` 精确匹配当前目录；父目录只显示日期文件夹，不重复展示子目录文件
- 完整报销、用餐证明快捷导出与发票快捷导出均先写入临时文件，再仅复制一次到 `materials/YYYYMMDD/`；无论成功或失败都会清理临时文件
- 文件可在系统文件管理器中直接查看
- 完整报销生成后进入逐项结果页；成功材料可打开下载成果、预览会话副本或分享，失败材料可重试，用户也可分享全部或按需打包 ZIP

---

## 助手与模型供应商

- `/assistant` 独立于原有待关联订单页面。常用问法由 `LedgerReader` 在本机处理，记录顺序和引用绑定当时结果。点击详情前重新校验。纯文字聊天排除查账结果。每次授权的工具查询由 `dart_agent_core` 的 `StatefulAgent` 驱动，限 4 次模型请求与 6 次只读调用。模型无权执行 SQL、读任意附件、打开路由或发出写入。
- 选中附件后可在本机用 OCR 或 PDF 原文识别，逐项核对字段及来源。识别草稿在批内及账本查重，同号异额、同图异类及疑似重复留待复核。分别授权单份模型提取，不沿用表单上传授权。
- `PairReview` 读取未占用订单、未关联发票和整票历史。候选按店枚举，比较单笔、跨月及非连续的多笔组合。金额以分计算，差额不等同于配送费。明确可开票额优先于实付减已知配送费。每张票最多检查 12000 个候选、每组 6 笔、展示 8 组。资料不足或候选冲突需用户核对。
- 助手顶栏的「模型供应商」直达云端配置，设置中的「模型管理」同时保留本地模型。默认项为 DeepSeek V4.1 Flash（`deepseek-flash`），允许手填模型 ID 或从验证返回的列表切换模型。旧版已连接的官方账户沿用默认值。短选项支持锚点浮层，长选项和读屏操作用可逐项聚焦的底部菜单。
- 官方 DeepSeek 连接可通过浏览器打开[官方密钥页](https://platform.deepseek.com/api_keys)。自定义 OpenAI 兼容连接使用独立的 HTTPS 基础地址和专用密钥，要求支持 `/models` 与 `/chat/completions`。只向选定地址验证模型，拒绝重定向。仅官方连接查询余额，仅默认官方模型估价。失败保留原连接。
- 切换供应商或基础地址需重新输入密钥。切换模型、密钥或接口后，按新连接隔离授权、会话与用量。助手、只读工具、单份补全和表单识别共用选择的模型。表单云识别需单独开启，文字和图片分别授权，发送前复核连接快照。
- Android Keystore 保护本机密钥，密文存放在 `noBackupFilesDir`。旧连接先加密再回读验证，成功后移除旧明文，默认停用。仅原来选中的官方 DeepSeek 连接可确认复用。可清除旧配置，断开当前连接会清除本机凭据，官网密钥撤销由用户在开放平台完成。
- 今日和本月的用量按本机时区与本次连接统计，费用依据模型、计费时段与返回的用量估算，缺失数据标为待确认。余额来自账户查询，最终账单以服务商为准。用量、密钥、上传许可与对话均不进入应用备份。系统备份排除旧偏好、业务库和恢复目录。

### 本机任务与进度

- `TaskHub` 串行处理文件。原件、识别结果与批次状态保存在私有目录 `assistant_tasks`。离开页面可继续已启动的本机处理。中断后以回执和文件摘要核对，未保存的部分保留为待办。继续操作需用户主动触发。还原账本会使旧任务和通知操作失效。
- 通知默认关闭。经用户启用，普通对话使用常规通知。仅从前台启动的本机文件工作使用 dataSync 前台服务。多份文件且用户要求实时关注时向 Android 16 及以上请求 Live Updates。无法提升时使用普通通知，拒绝通知时仍可用应用内进度。进程终止后不自动重发模型请求。
- 通知操作绑定随机批次、代次，更新按序检查。系统备份及传输排除任务、进度偏好和助手恢复文件。验证系统交互可在专用模拟器运行 `flutter test -d <设备> --dart-define=ASSISTANT_NOTIFICATION_ACTION=true integration_test/assistant_progress_test.dart`，允许通知，退到桌面，检查进度 2/5 并点击停止。

### 自动保存与按店匹配

- 「助手 → 操作历史 → 自动保存与关联」分别管理新附件自动保存和每家店的历史匹配。默认关闭。只有新发送、未附额外要求或明确要求保存、标有本机来源且关键字段完整的单据才能自动入库。应用在读取前和提交事务内检查授权。已中断或待核对的批次需要手动继续。自动保存不触发额外模型请求。
- `AssistantLearning` 在事务中先计算候选，写入成功后再对照用户实际选择的整组订单 ID。旧账本关联可供推荐，手动核实旧记录只确认店铺映射。自动关联和系统预选不贡献命中样本。近 180 天至少 3 张可信票、跨 2 个开票日且无门店冲突，并要求同类至少 10 次证据完整、整组命中的人工选择。按单开或合开、零差或正差分别判断。以上为保守试运行门槛，未用真实用户数据测出准确率。
- 对已授权的店铺，仅在可开票额或实付减明确配送费逐笔可核且整组金额相符、搜索完整、无其他候选、无重复占用时自动关联。关闭自动保存时只预选组合，仍需手动确认。错配和后续改动会使相关证据或授权失效。无法确认时已入库的发票可通过助手待办核对，关联动作有单独的回执，撤销时不删除原单。
- 数据库 v3 打开时幂等安装本机学习表、按店授权、独立保存设置、辅助金额和待核对项。应用备份仍只导出三张业务表及在用原件。还原后清空授权和学习，历史关系重新待核实。清空学习保留自动保存设置、待办和业务数据。

### 提交与回退

- `ReviewDesk` 先显示识别结果和重复项，按用户选择生成有时效的 `JournalPlan`。审批流程与模型隔离。“只查重”“先看看”等限制优先。手工表单、导出、清理、备份还原与助手变更共用 `LedgerCoordinator`，避免复制文件与替换账本交错。
- `AssistantJournal` 绑定账本实例和版本，复核哈希、批内及账本重复，先准备唯一文件，再在 SQLite 事务内写入业务记录、关联及回执。关联使用冲突中止，禁止自动抢占。批次重试读取已提交的回执。UI 刷新在提交之后执行。
- 核对页用可勾选的组合列出每笔金额、实付合计、票面差额和匹配依据。重复占用的组合加锁，已预选、证据不足和需人工确认的情形直接标出。识别期间可返回助手继续处理或停止任务。核对、回退和店铺授权的一般规则可点信息按钮查看。
- 操作历史可按条或批次撤销、重做。长回复可展开查看全文，确认前分组列出变更、保留项和风险。长按对话或输入 `/rewind` 选择仅会话、仅账本或两者一起回退。历史只保留 30 天，聊天分支位于进程内。手工写入触发版本变更，即使改回原值，也不能由助手覆盖。撤销有依赖的记录须先解除依赖，未确认的跨批次改动会阻止整组回退。重做不调用云端服务。
- 附件在活动目录与应用私有恢复目录间按 SHA-256 校验，先复制、提交后再核对引用。启动和读取历史时处理断点及过期记录。系统相册、模型请求和费用、分享和导出文件不随回退改变。

## OCR 集成说明

### 识别流程

AI 识别按用户设置路由：
1. **未设置**: 模型管理直接显示配置。点击识别时可选纯手工、本地模型和云端模型；纯手工可直接返回填写，选择模型则进入设置并在配置完成后继续本次识别。
2. **本地 MNN**: 仅在 `filesDir/qwen3.5-0.8b` 中的必需文件完整时可启用；用户选择本地模型后会立即后台预加载，应用启动时若仍选择本地模型也会自动预加载，关闭本地模型会取消/释放加载中的 LLM；识别时使用 RapidOcrAndroidOnnx 进行文字检测和识别，再用 Qwen3.5-0.8B-MNN 做结构化提取。
3. **云端文本识别**　默认在本机执行 OCR 或提取 PDF 文字，取得文字上传许可后调用所选的模型。
4. **原图识别**　单独开启并取得图片上传许可后，用 `image_url` 发送图片。PDF 仍只发送提取文字。

### 模型文件

| 文件 | 用途 | 位置 |
|------|------|------|
| `ch_PP-OCRv3_det_infer.onnx` | 文本检测模型 | OcrLibrary AAR内置 |
| `ch_PP-OCRv3_rec_infer.onnx` | 文本识别模型 | OcrLibrary AAR内置 |
| `ch_ppocr_mobile_v2.0_cls_infer.onnx` | 文本方向分类 | OcrLibrary AAR内置 |
| `ppocr_keys_v1.txt` | 字符字典 | OcrLibrary AAR内置 |
| `qwen3.5-0.8b/` | Qwen3.5-0.8B MNN模型 | `filesDir/`，在线逐文件下载（可选 hf-mirror/Hugging Face，跳过已验证文件并保留取消后的部分下载）或从 ZIP 导入 |

### Android原生集成

- **OCR 引擎**使用 RapidOcrAndroidOnnx 1.3.0，64 位版本链接 ONNX Runtime 1.23.2。原生库加载失败时返回识别不可用，保留手工录入。
- **LLM 推理**　本地 MNN 3.4.1 或用户选择的云端模型。
- **代码位置**:
  - `android/app/src/main/cpp/` - Native C++代码
  - `android/app/src/main/jniLibs/` - MNN预编译库
  - `android/app/src/main/kotlin/.../MainActivity.kt` - Flutter MethodChannel
  - `android/app/src/main/kotlin/.../MnnEngine.kt` - MNN LLM引擎封装

### Android ABI 与 AVD 运行说明

- MNN LLM native runtime 当前仅随 `arm64-v8a` 打包。
- 普通 `flutter run` 或 Android Studio 在 x86_64 AVD 上可能传入 `android-x64`；这种情况下构建只打印警告，不中止，应用应能启动，但运行时会按 `applicationInfo.nativeLibraryDir` 判断当前安装 ABI 并跳过 MNN 加载。
- 如需在 x86_64 AVD 上通过 ARM64 translation 测试 MNN，需要先执行 `flutter build apk --debug --target-platform android-arm64`，再使用 `adb install -r build/app/outputs/flutter-apk/app-debug.apk` 安装，并用 `adb shell am start -n com.acautomaton.receipt.tamer/.MainActivity` 启动，必要时再 `flutter attach`。
- 不要仅用 `Build.SUPPORTED_ABIS.contains("arm64-v8a")` 判断能否加载 MNN；x86_64 AVD 的设备 ABI 列表可能包含 arm64，但 x86_64 进程不能混加载 arm64 so。

### MNN框架优势

- **性能优化**: 专为移动端设计，ARM NEON优化
- **模型压缩**: 支持4-bit量化，模型体积小
- **内存效率**: 低内存占用，适合移动设备
- **Qwen3.5支持**: 3.4.1新增Linear Attention算子，支持Qwen3.5系列模型
- **资源管理**: 内置Executor，自动管理计算资源
- **预期性能**: 5-15 tokens/sec (相比llama.cpp的1.27 tokens/sec提升5-10倍)

---

## 构建与运行

Flutter 3.50.3 自带 Dart 3.14.3。应用接入 `flutter_miuix`，保留 `material_ui`、`cupertino_ui` 提供的宿主和本地化代理。Android 编译平台为 API 37.2，目标 API 37，最低 API 24。使用 Gradle 9.6.0、AGP 9.4.0、Kotlin 2.4.20、JVM 17 字节码、NDK 28.2.13676358 和 CMake 3.18.1。

部分插件仍应用外置 Kotlin 插件，暂时保留 `android.builtInKotlin=false` 与 `android.newDsl=false`。根构建脚本统一 Android 库的 Java 和 Kotlin 字节码目标，并为仍指定较低编译平台的库补齐 SDK 依赖。升级分享、设备信息和偏好设置等插件后再复核这两个兼容开关。

Android APK 使用 legacy JNI packaging。原生库在 APK 内压缩，系统在安装或升级时解压一次。调试或集成测试与发布模式之间切换时，构建命令保留默认的依赖解析步骤，以便 Flutter 按构建模式刷新插件注册表，避免发布包引用测试插件。

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter run

flutter build apk --debug --target-platform android-arm64
flutter build apk --release --target-platform android-arm64
```

### 16 KB 内存页与原生库复验

- 常规开发使用仓库中的预编译库。先通过 Git LFS 检出 `android/app/libs/OcrLibrary-1.3.0-release.aar`。64 位 OCR 仅替换 `arm64-v8a` 和 `x86_64` 的 RapidOCR、ONNX Runtime 动态库，保留原 Java 接口、字典和模型。MNN 3.4.1 使用 KleidiAI 1.14.0，保留 OpenCL、Vulkan 和 LLM 能力。
- 需要重建时，在 Windows 上配置 `ANDROID_HOME`，另装 SDK CMake 3.22.1，使用 Python 3.10+ 和支持 7z 的系统 `tar.exe` 运行 `python tools/rebuild_android_native.py`。脚本校验上游归档 SHA-256，用 NDK 28.2.13676358 生成原生库，检查 ELF LOAD 段对齐。输出在 `build/android-native/out/`，不会覆盖工程。审查后将 AAR 和 `arm64-v8a/` 分别更新到 `android/app/libs/` 和 `android/app/src/main/jniLibs/`。
- 使用无个人数据的专用模拟器，运行 `flutter test -d <设备编号> integration_test/native_document_test.dart`。该测试会安装、卸载应用，用一页合成 PDF 校验渲染及金额识别。它不改变业务中扫描件的导入方式。
- 发布前核对 APK 签名、清单、权限、ABI 和 16 KB 对齐。用 `zipalign -c -P 16 4` 检查包布局，同时用 `llvm-readelf -lW` 检查包内每个 64 位库的 LOAD 段对齐至少为 `0x4000`。在 `adb shell getconf PAGE_SIZE` 为 16384 的设备上复验启动和原生库加载。ARM64 真机另测模型推理。

---

## 应用更新发布规范

应用通过 GitHub Release 实现检查更新功能。检查最新版本、读取更新历史及下载 APK 时，优先使用 `github.akams.cn` 提供的镜像节点；镜像连续失败 3 次后回退 GitHub 官方源。下载失败后用户手动继续时，会重新从镜像源开始尝试并保留断点续传。仅在安装权限确认后、真正拉起系统安装器前持久化待清理路径、目标版本及安装前的版本/构建号；应用从安装器返回或更新后首次启动时，只有安装身份确实发生变化且当前版本达到目标版本才删除临时 APK。用户退出安装器、实际版本与构建号未变化时继续保留完整安装包，再次更新可直接复用而无需重新下载。发布新版本时需遵循以下规范。

### GitHub Release 格式约定

| 字段 | 格式要求 | 示例 |
|------|---------|------|
| tag_name | `v` + 版本号 | `v1.0.0` |
| name | 版本标题 | `ReceiptTamer v1.0.0` |
| body | 更新说明（Markdown格式） | 见下方示例 |
| assets | APK安装包 | `app-release.apk` |

### 发布流程

1. **更新版本号**
   ```yaml
   # pubspec.yaml
   version: 1.0.1+2  # 版本号+构建号
   ```

2. **构建APK**
   ```bash
   flutter build apk --release
   ```

3. **创建Git标签**
   ```bash
   git tag v1.0.1
   git push origin v1.0.1
   ```

4. **创建GitHub Release**
   - 进入仓库的 Releases 页面
   - 点击 "Draft a new release"
   - 选择标签 `v1.0.1`
   - 填写标题和更新说明
   - 上传构建的APK文件 (`build/app/outputs/flutter-apk/app-release.apk`)
   - 发布

### 更新说明示例

```markdown
## 新功能
- 添加XXX功能

## 优化
- 优化XXX体验

## 修复
- 修复XXX问题

## 注意事项
- 如有重要提示请在此说明
```

### 配置项

GitHub 仓库配置位于 `lib/core/constants/app_constants.dart`：

```dart
// GitHub Release Configuration
static const String githubOwner = 'AccAutomaton';  // GitHub 用户名
static const String githubRepo = 'ReceiptTamer';  // 仓库名
static const String githubMirrorSourceUrl = 'https://github.akams.cn/';
static const String githubMirrorProxyBaseUrl = 'https://gh.dpik.top';
static const int githubMirrorMaxAttempts = 3;
```

### 注意事项

1. **版本号格式**: 必须使用语义化版本号 (Semantic Versioning)，如 `v1.0.0`、`v1.1.0`、`v2.0.0`
2. **APK文件**: Release 中必须包含 `.apk` 文件，否则应用无法下载更新
3. **更新说明**: `body` 字段会在更新对话框中显示，建议填写清晰的更新内容
4. **API限制**: GitHub API 未认证请求限制 60次/小时/IP，一般足够使用
5. **下载源回退**: 镜像 API 或 APK 下载连续失败 3 次后才请求 GitHub 官方源；用户手动继续下载时重新执行同一顺序，并复用已下载的部分文件
6. **安装包清理**: 系统安装器启动前记录待清理路径、目标版本及安装前版本/构建号；从安装器返回或应用更新后的首次启动会核对当前身份，只有版本或构建号已变化且达到目标版本才删除 APK 并清除记录。退出安装器而未完成安装时保留文件与记录，完整安装包可在下次尝试时直接复用

---

## 备份功能说明

### 备份包结构

备份文件为zip格式，包含以下内容：

```
backup.zip
├── manifest.json          # 备份元数据
├── database/
│   └── receipt_tamer.db   # 数据库文件
├── images/                # 图片目录
│   └── *.jpg, *.png...
└── pdfs/                  # PDF目录
    └── *.pdf
```

### manifest.json 结构

```json
{
  "version": "2.0",
  "app_version": "1.0.0",
  "database_version": 3,
  "backup_time": "2026-03-27T10:30:00Z",
  "order_count": 50,
  "invoice_count": 30,
  "image_count": 80,
  "pdf_count": 30
}
```

### 完整性校验

- 创建备份时从一致的账本快照重建订单、发票、关系三张白名单业务表，只复制有效引用的附件，生成 ZIP 后再按还原入口的同一套规则自检；校验不通过会删除本次输出，不报告备份成功。输出路径不得指向正在使用的数据库文件或应用图片/PDF 目录，避免备份过程覆盖源数据。
- 检查 ZIP 头与归档结构、`manifest.json` 必需字段和计数、SQLite 文件头、`integrity_check`、`foreign_key_check`、`user_version`、必需表与列。清单中的订单、发票、图片和 PDF 数量必须与数据库及归档内容一致。
- 数据库中每个非空附件引用都必须能映射到归档内存在且非空的文件：订单附件按图片校验；发票附件依扩展名分别按图片或 PDF 校验。仅有合法清单但数据库损坏、附件缺失或空文件的包都会在修改现有数据前被拒绝。
- 版本 1 数据库只在隔离副本中迁移：先清理孤立关系和同一订单的重复发票关系，再建立 `order_id` 唯一索引并执行完整外键/结构检查；隔离迁移与验证全部通过后才允许进入正式还原。

- 新备份使用清单 2.0，兼容读取清单 1.0。数据库、历史字段、外来触发器或未引用文件不能绕过白名单导入。覆盖或增量还原成功后更换账本标识，旧会话的引用、审批和恢复点失效。原有账目关联仅作为推荐线索。

### 还原模式

**覆盖还原**：
- 先以稳定的内容冲突文件名非破坏地写入新附件，并将暂存数据库中的附件路径改写为实际落盘路径；暂存数据库和附件再次验证通过后，才关闭现有数据库、清理 sidecar、保留回滚副本并以原子替换提交新数据库。
- 原子 `rename` 是覆盖还原的唯一提交边界：提交前失败会保留旧数据库/旧附件并清理本次新增文件；`rename` 已完成后即使替换回调再抛错，也按已提交继续复验，复验通过时以成功并附警告结束。提交后复验失败或提交状态无法确认时保留新附件及数据库副本，绝不按提交前路径删除新媒体；只有新数据库复验成功后才删除旧附件。进程在提交边界任一侧中断时，最多遗留不被引用的额外附件，不会暴露数据库引用缺失附件的半还原状态。
- 适用于数据迁移或设备更换。

**增量还原**：
- 保留现有数据，通过记录指纹识别已经导入的订单和发票；同一个备份重复还原不会重复插入记录，附件使用稳定的内容冲突文件名，重复运行结果保持一致。
- 旧备份自身若含同一订单的多张发票关系，隔离迁移只保留最近更新/收录的一张；若备份关系与现有订单关系冲突，保留现有关系、跳过冲突关系，并在完成结果中返回明确警告。

### 操作期间交互

- 创建、校验或还原进行中时，备份对话框禁止点击遮罩关闭，也拦截系统返回键，避免用户误以为后台文件事务已经停止；操作结束后再恢复正常关闭能力。
- 已提交的数据结果与后续页面刷新、进度或日志通知分开处理；提交后刷新失败会显示警告或重试入口，不把已经完成的文件/数据库事务误报为未执行。

### 版本兼容性

| 情况 | 处理方式 |
|------|---------|
| 备份数据库版本 > 当前版本 | 拒绝还原，提示更新应用 |
| 备份数据库版本 < 当前版本，应用版本相同 | 在隔离副本中升级并完整校验后还原 |
| 备份数据库版本 < 当前版本，应用版本不同 | 警告后在隔离副本中升级并完整校验，再还原 |
| 备份数据库版本 == 当前版本，应用版本不同 | 警告后允许还原 |

---
