import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/external_url_launcher.dart';

const _officialReleaseUrl =
    'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/latest';

class StartupRecoveryPage extends StatelessWidget {
  const StartupRecoveryPage({super.key, required this.failed});

  final bool failed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: failed ? 460 : 260),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    failed ? 'CampusHub 启动失败' : '正在启动 CampusHub…',
                    textAlign: TextAlign.center,
                    style: failed
                        ? theme.textTheme.headlineSmall
                        : theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  if (failed) ...[
                    const OfficialUpdateDownloadButton(),
                    const SizedBox(height: 8),
                    const Text(
                      '下载适合设备的官方 APK 后直接覆盖安装，请勿先卸载旧版。',
                      textAlign: TextAlign.center,
                    ),
                  ] else
                    LinearProgressIndicator(
                      minHeight: 3,
                      color: theme.colorScheme.primary,
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class OfficialUpdateDownloadButton extends StatelessWidget {
  const OfficialUpdateDownloadButton({super.key});

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final opened = await openInExternalBrowser(
        _officialReleaseUrl,
        logPrefix: '官方更新下载',
      );
      if (!opened && messenger != null && messenger.mounted) {
        AppFeedback.toastOn(messenger, '无法打开浏览器：$_officialReleaseUrl');
      }
    },
    icon: const Icon(Icons.open_in_new_rounded),
    label: const Text('打开官方更新下载页'),
  );
}
