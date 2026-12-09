import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/external_url_launcher.dart';

const _officialReleaseUrl =
    'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/latest';

class StartupSplashPage extends StatelessWidget {
  const StartupSplashPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Image.asset(
        'assets/brand/app_icon.png',
        width: 80,
        height: 80,
        excludeFromSemantics: true,
      ),
    ),
  );
}

class StartupRecoveryPage extends StatelessWidget {
  const StartupRecoveryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'CampusHub 启动失败',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  const OfficialUpdateDownloadButton(),
                  const SizedBox(height: 8),
                  const Text(
                    '下载适合设备的官方 APK 后直接覆盖安装，请勿先卸载旧版。',
                    textAlign: TextAlign.center,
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
