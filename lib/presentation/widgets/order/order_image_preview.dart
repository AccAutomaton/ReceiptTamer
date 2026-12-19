import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/widgets/common/receipt_preview.dart';

class OrderImagePreview extends StatelessWidget {
  const OrderImagePreview({
    super.key,
    required this.imagePath,
    this.height,
    this.width,
    this.interactive = true,
    this.onTap,
    this.placeholder,
  });

  final String imagePath;
  final double? height;
  final double? width;
  final bool interactive;
  final VoidCallback? onTap;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) => ReceiptPreview(
    imagePath: imagePath,
    height: height,
    width: width,
    interactive: interactive,
    placeholder: placeholder,

    onOpen:
        onTap ??
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FullScreenImagePreview(imagePath: imagePath),
          ),
        ),
  );
}

class FullScreenImagePreview extends ReceiptImageViewer {
  const FullScreenImagePreview({super.key, required super.imagePath})
    : super(subject: '分享订单图片');
}
