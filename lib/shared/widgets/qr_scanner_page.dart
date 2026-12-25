import 'package:prism_ui/campus.dart';
import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/system_surface/system_settings_launcher.dart';
import './glass_top_bar.dart';
import './app_feedback.dart';

class QrScannerPage extends StatefulWidget {
  const QrScannerPage({
    super.key,
    this.title = '扫一扫',
    this.hint = '将二维码/条码放入框内即可自动扫描',
  });

  final String title;
  final String hint;

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  final ImagePicker _imagePicker = ImagePicker();

  bool _hasScanned = false;
  bool _torchOn = false;
  bool _pickingImage = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  void _completeWithCode(String rawValue) {
    if (_hasScanned || !mounted) return;
    final trimmed = rawValue.trim();
    if (trimmed.isEmpty) return;

    _hasScanned = true;
    unawaited(_scannerController.stop());
    Navigator.of(context).pop({'code': trimmed});
  }

  void _onDetect(BarcodeCapture capture) {
    if (_hasScanned) return;
    final barcode = capture.barcodes.firstOrNull;
    final rawValue = barcode?.rawValue;
    if (rawValue == null || rawValue.trim().isEmpty) return;
    _completeWithCode(rawValue);
  }

  Future<void> _toggleTorch() async {
    try {
      await _scannerController.toggleTorch();
      if (!mounted) return;
      setState(() => _torchOn = !_torchOn);
    } catch (_) {
      if (!mounted) return;
      AppFeedback.toast(context, '当前设备不支持开启闪光灯');
    }
  }

  Future<void> _pickAndScanFromGallery() async {
    if (_pickingImage || _hasScanned) return;
    setState(() => _pickingImage = true);
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      final capture = await _scannerController.analyzeImage(picked.path);
      final rawValue = capture?.barcodes.firstOrNull?.rawValue;
      if (rawValue == null || rawValue.trim().isEmpty) {
        if (!mounted) return;
        AppFeedback.toast(context, '未在所选图片中识别到二维码');
        return;
      }
      _completeWithCode(rawValue);
    } catch (_) {
      if (!mounted) return;
      AppFeedback.toast(context, '图片识别失败，请换一张清晰的二维码图片');
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  Future<void> _openAppPermissionSettings() async {
    final result = await SystemSettingsLauncher.instance.open(
      SystemSettingsTarget.appDetails,
    );
    if (!mounted) return;
    if (result == SystemSettingsOpenResult.unavailable) {
      AppFeedback.toast(context, '请在系统设置中为「嘉兴大学」开启相机权限');
    }
  }

  Widget _buildPermissionOrCameraError(
    BuildContext context,
    MobileScannerException error,
  ) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    final platformCode = error.errorDetails?.code;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl + AppSpacing.xs,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              denied
                  ? Icons.no_photography_outlined
                  : Icons.videocam_off_outlined,
              size: 52,
              color: Colors.white70,
            ),
            const SizedBox(height: 16),
            Text(
              denied ? '需要相机权限才能扫码' : '相机暂时无法启动',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              denied ? '开启相机权限即可扫码，也可从相册选图。' : '请重试，或从相册选择二维码。',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.78),
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
            if (kDebugMode) ...[
              const SizedBox(height: 8),
              Text(
                '诊断码：${error.errorCode.name}'
                '${platformCode == null ? '' : ' / $platformCode'}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.58),
                  fontSize: 11,
                ),
              ),
            ],
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                if (denied)
                  CampusButton.icon(
                    onPressed: _openAppPermissionSettings,
                    icon: const Icon(Icons.settings_outlined, size: 18),
                    label: const Text('前往开启权限'),
                  ),
                CampusButton.icon(
                  variant: CampusButtonVariant.ghost,
                  onPressed: () => unawaited(_scannerController.start()),
                  icon: const Icon(
                    Icons.refresh_rounded,
                    size: 18,
                    color: Colors.white,
                  ),
                  label: const Text(
                    '重试',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
                CampusButton.icon(
                  variant: CampusButtonVariant.ghost,
                  onPressed: _pickingImage ? null : _pickAndScanFromGallery,
                  icon: const Icon(
                    Icons.photo_library_outlined,
                    size: 18,
                    color: Colors.white,
                  ),
                  label: const Text(
                    '相册选图',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_hasScanned) {
          unawaited(_scannerController.stop());
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: GlassTopBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(widget.title),
          actions: [
            IconButton(
              tooltip: _torchOn ? '关闭闪光灯' : '打开闪光灯',
              onPressed: _toggleTorch,
              icon: Icon(
                _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
              ),
            ),
            IconButton(
              tooltip: '从相册选择二维码',
              onPressed: _pickingImage ? null : _pickAndScanFromGallery,
              icon: const Icon(Icons.photo_library_outlined),
            ),
          ],
        ),
        body: Stack(
          children: [
            MobileScanner(
              controller: _scannerController,
              onDetect: _onDetect,
              errorBuilder: _buildPermissionOrCameraError,
            ),
            ValueListenableBuilder<MobileScannerState>(
              valueListenable: _scannerController,
              builder: (context, state, _) {
                if (state.error != null) {
                  return const SizedBox.shrink();
                }
                return Stack(
                  children: [
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          width: 250,
                          height: 250,
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white, width: 2),
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 72,
                      left: 24,
                      right: 24,
                      child: Text(
                        widget.hint,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
