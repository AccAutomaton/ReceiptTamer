import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../data/services/file_service.dart';
import 'feature_icon.dart';

enum StorageType {
  images('图片', FeatureIcon.blue),
  pdfs('PDF', Color(0xFFEF5057)),
  data('账本', FeatureIcon.jade),
  model('模型', FeatureIcon.indigo),
  assistant('助手', Color(0xFF089CBF)),
  inbox('待导入', Color(0xFFC855AE)),
  cache('缓存', FeatureIcon.orange);

  final String label;
  final Color color;
  const StorageType(this.label, this.color);
}

/// Keep the actual proportions. Small items are still listed in the legend.
class StorageRingChart extends StatelessWidget {
  const StorageRingChart({
    super.key,
    required this.storageData,
    this.size = 168,
    this.strokeWidth = 15,
    this.spacing = 2,
  });

  final Map<String, int> storageData;
  final double size;
  final double strokeWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = storageData.values.fold(0, (a, b) => a + b);
    final amount = FileService().formatFileSize(total);
    return Semantics(
      label: '总计 $amount',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _UsagePainter(
            storageData,
            total,
            strokeWidth,
            spacing,
            theme.colorScheme.surfaceContainerHighest,
          ),
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(strokeWidth + 10),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      amount,
                      maxLines: 1,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '总计',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UsagePainter extends CustomPainter {
  _UsagePainter(this.data, this.total, this.stroke, this.spacing, this.track);
  final Map<String, int> data;
  final int total;
  final double stroke;
  final double spacing;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - stroke) / 2;
    if (radius <= 0) return;
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    if (total == 0) {
      canvas.drawCircle(center, radius, brush..color = track);
      return;
    }
    final bounds = Rect.fromCircle(center: center, radius: radius);
    var angle = -math.pi / 2;
    for (final type in StorageType.values) {
      final value = data[type.name] ?? 0;
      if (value <= 0) continue;
      final sweep = 2 * math.pi * value / total;
      final gap = value == total
          ? 0.0
          : math.min(spacing / radius, sweep * .18);
      canvas.drawArc(
        bounds,
        angle + gap / 2,
        sweep - gap,
        false,
        brush..color = type.color,
      );
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(_UsagePainter old) =>
      data != old.data ||
      total != old.total ||
      stroke != old.stroke ||
      spacing != old.spacing ||
      track != old.track;
}

class StorageLegend extends StatelessWidget {
  const StorageLegend({super.key, required this.storageData});
  final Map<String, int> storageData;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final files = FileService();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final type in StorageType.values)
          if (storageData.containsKey(type.name))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: MergeSemantics(
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: type.color,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 10),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 2,
                        children: [
                          Text(type.label, style: theme.textTheme.bodyMedium),
                          Text(
                            files.formatFileSize(storageData[type.name]!),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
