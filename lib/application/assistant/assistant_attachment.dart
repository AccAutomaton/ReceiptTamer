import 'package:path/path.dart' as p;

/// A local picker result. Pass this object only as route extra, never as
/// a URL parameter, a system share, or part of the chat payload.
class AssistantAttachment {
  const AssistantAttachment(this.path);

  static const extensions = ['jpg', 'jpeg', 'png', 'webp', 'pdf'];

  final String path;

  String get name => p.basename(path);
  bool get isPdf => p.extension(path).toLowerCase() == '.pdf';
  bool get supported =>
      extensions.any((ext) => p.extension(path).toLowerCase() == '.$ext');
}
