import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';
import '../widgets/common/app_notice.dart';

final _project = Uri.https(
  'github.com',
  '/${AppConstants.githubOwner}/${AppConstants.githubRepo}/',
);

Future<void> openProjectPage(BuildContext context, {bool releases = false}) =>
    openWebPage(context, releases ? _project.resolve('releases') : _project);

Future<void> openWebPage(BuildContext context, Uri? uri) async {
  if (!context.mounted) return;
  if (uri != null &&
      (uri.isScheme('https') || uri.isScheme('http')) &&
      uri.host.isNotEmpty) {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      if (!context.mounted ||
          await launchUrl(uri, mode: LaunchMode.platformDefault)) {
        return;
      }
    } catch (_) {
      // A browser may be missing or unavailable in the active Android profile.
    }
  }
  if (context.mounted) AppNotice.error(context, '无法打开网页');
}

String updateFailureMessage(String? error, {bool history = false}) {
  if (error == 'RATE_LIMITED') return 'GitHub 请求受限';
  if (error == 'NO_RELEASE' || error == 'Repository not found') {
    return '未找到发布信息';
  }
  if (error != null && error.startsWith('Server returned ')) {
    final status = int.tryParse(error.substring('Server returned '.length));
    if (status != null) return 'GitHub 暂时不可用（$status）';
  }
  final reason = error?.toLowerCase() ?? '';
  if (const [
    'socketexception',
    'clientexception',
    'failed host lookup',
    'connection refused',
    'connection reset',
    'network is unreachable',
    'timed out',
    'timeout',
    'handshakeexception',
  ].any(reason.contains)) {
    return '网络连接失败';
  }
  return history ? '更新历史加载失败' : '检查更新失败';
}
