# Android 视觉回归验收

本目录保存 ReceiptTamer「主界面与助手」的可复现 Flutter 截图资产。当前信息架构以
`PROCESSING.md`、生产 Flutter 页面和测试场景清单为准；临时 HTML 设计稿仅供本地开发
参考且不进入 Git。长期行为由首页、账页、报销流程的单元与 Widget 测试约束，视觉由
本目录的真实 Golden 约束。

## 固定条件

- 固定时钟：`2026-07-10 10:24:00 +08:00`
- 视口：Android 常规 `412×915`、紧凑 `360×800`
- 主题：light、dark
- 文本缩放：`1.0`、`1.3`、`2.0`
- 设备像素比：`1.0`
- 动效：启用系统“减少动态效果”
- 界面使用 MiSans 与 Noto Sans SC，全部从仓库资产加载。

`scenarios/manifest.json` 保存 32 个路由、屏幕和新增面板候选截图目标。它是覆盖计划，
不代表全部目标都已经生成 Golden。

## 当前基线

共 48 张 Flutter PNG，使用模拟账本，覆盖 14 个页面或状态。每组使用的视口、颜色与字号以文件名为准。

| 测试文件 | 张数 | 检查内容 |
| --- | ---: | --- |
| `ledger_representative_golden_test.dart` | 14 | 首页总览的 12 种视口、主题与字号组合，另有 2 张信息流与悬浮导航 |
| `relief_shell_component_golden_test.dart` | 8 | 订单、发票两种月账，吸顶筛选、快速跳月及五栏导航 |
| `assistant_golden_test.dart` | 3 | 居中助手、模型供应商、附件草稿、输入区及导航 |
| `reimbursement_check_golden_test.dart` | 6 | 按订单或发票选择、同票联动、范围外确认及底部操作 |
| `quick_export_golden_test.dart` | 2 | 用餐证明和发票快捷导出 |
| `receipt_details_golden_test.dart` | 6 | 订单、发票详情的金额、原件状态和关联明细 |
| `receipt_editor_golden_test.dart` | 6 | 两类手工录入的全部字段、选择原件、识别和保存入口 |
| `settings_golden_test.dart` | 3 | 设置分组、模型管理和供应商入口 |

## 运行

```powershell
flutter test test/goldens
flutter test --update-goldens test/goldens/assistant_golden_test.dart
flutter test --update-goldens test/goldens/ledger_representative_golden_test.dart
flutter test --update-goldens test/goldens/relief_shell_component_golden_test.dart
flutter test --update-goldens test/goldens/reimbursement_check_golden_test.dart
```

更新基线前必须先运行 `flutter test test/home_overview_test.dart
test/ledger_month_sheet_test.dart test/reimbursement_ui_flow_test.dart`，人工核对 412/360、
浅暗色和大字体截图，并删除 `test/goldens/failures/` 中的临时差异图。不得用更新 PNG
掩盖功能、路由或文案回归。
