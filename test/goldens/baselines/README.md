# Golden 基线

此目录保存 48 张由 Flutter 测试生成的 PNG。各场景数量和生成测试见[视觉回归验收](../README.md)。

- 名称由页面或状态、视口、主题和字号组成。常规视口为 412×915，紧凑视口为 360×800。
- `home-feed` 展示内容滚入悬浮导航下方的状态。`relief-shell` 与 `invoice-shell` 分别覆盖订单和发票。底部依次为首页、订单、助手、发票、报销。
- 测试使用模拟数据。详情页会显示原件缺失状态，真实图片和 PDF 的交互另由预览测试覆盖。
- 当前基线使用 Windows、Flutter 3.50.3 和 Dart 3.14.3 生成。

使用下列命令更新对应分组：

```powershell
flutter test --update-goldens test/goldens/ledger_representative_golden_test.dart
flutter test --update-goldens test/goldens/relief_shell_component_golden_test.dart
flutter test --update-goldens test/goldens/reimbursement_check_golden_test.dart
```

更新前运行首页、账页与报销流程的 Widget 测试并人工检查差异；不要提交 `failures/`
临时图。
