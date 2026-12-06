import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/update/apk_download_route.dart';
import 'package:jxu_campus_hub/core/update/apk_update_controller.dart';
import 'package:jxu_campus_hub/core/update/update_model.dart';
import 'package:jxu_campus_hub/core/update/update_progress_text.dart';
import 'package:jxu_campus_hub/core/update/update_source.dart';

import '../../helpers/fake_apk_update_transport.dart';
import '../../helpers/mock_http_client_adapter.dart';

const String _shaBaseA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const String _shaTargetA =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const String _shaPatchA =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
const String _shaOther =
    'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd';

const String _fullApkUrl =
    'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/JXU-CampusHub-v1.2.2-arm64-v8a.apk';
const String _deltaCanonicalUrl =
    'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff';
const String _manifestCanonicalUrl =
    'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json';

String _manifestSha256(Map<String, dynamic> manifest) =>
    sha256.convert(utf8.encode(jsonEncode(manifest))).toString();

Map<String, dynamic> _validManifest() => <String, dynamic>{
  'schema': 1,
  'targetTag': 'v1.2.2',
  'patches': <Map<String, dynamic>>[
    <String, dynamic>{
      'abi': 'arm64-v8a',
      'baseTag': 'v1.2.0',
      'baseVersion': '1.2.0',
      'baseSha256': _shaBaseA,
      'baseSize': 39000000,
      'targetSha256': _shaTargetA,
      'targetSize': 40000000,
      'fileName': 'JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff',
      'size': 1500000,
      'sha256': _shaPatchA,
    },
  ],
};

/// 含 APK + 差分包 + 清单资产的标准 release payload。
Map<String, dynamic> _releasePayload({
  bool withR2Marker = false,
  String? manifestDigest,
  bool includeHdiffAsset = true,
}) {
  final assets = <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 901,
      'name': 'JXU-CampusHub-v1.2.2-arm64-v8a.apk',
      'size': 40000000,
      'digest': 'sha256:$_shaTargetA',
      'browser_download_url': _fullApkUrl,
    },
    if (includeHdiffAsset)
      <String, dynamic>{
        'id': 902,
        'name': 'JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff',
        'size': 1500000,
        'digest': 'sha256:$_shaPatchA',
        'browser_download_url': _deltaCanonicalUrl,
      },
    <String, dynamic>{
      'id': 903,
      'name': 'delta-manifest.json',
      if (manifestDigest != null) 'digest': 'sha256:$manifestDigest',
      'browser_download_url': _manifestCanonicalUrl,
    },
    if (withR2Marker) <String, dynamic>{'id': 904, 'name': 'r2-mirror.json'},
  ];
  return <String, dynamic>{
    'tag_name': 'v1.2.2',
    'html_url':
        'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/tag/v1.2.2',
    'published_at': '2026-12-06T00:00:00Z',
    'assets': assets,
  };
}

GitHubReleaseUpdateSource _sourceFor(MockHttpClientAdapter adapter) {
  return GitHubReleaseUpdateSource(
    dio: Dio()..httpClientAdapter = adapter,
    latestReleaseApiUrl: 'https://api.github.com/repos/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
    releaseMirrorPrefix: 'https://edgeone.gh-proxy.org/',
    deviceAbiProvider: () => 'arm64-v8a',
  );
}

AppRelease _releaseWithDelta({bool r2Available = true}) {
  return AppRelease(
    version: '1.2.2',
    changelog: 'fix delta',
    downloadUrl: _fullApkUrl,
    releaseUrl:
        'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/tag/v1.2.2',
    publishedAt: DateTime.utc(2026, 12, 6),
    canonicalAssetUrl: _fullApkUrl,
    assetId: 901,
    assetFileName: 'JXU-CampusHub-v1.2.2-arm64-v8a.apk',
    assetSizeBytes: 40000000,
    assetSha256: _shaTargetA,
    r2MirrorAvailable: r2Available,
    deltaPatches: const <DeltaPatchEntry>[
      DeltaPatchEntry(
        abi: 'arm64-v8a',
        baseTag: 'v1.2.0',
        baseVersion: '1.2.0',
        baseSha256: _shaBaseA,
        baseSizeBytes: 39000000,
        targetSha256: _shaTargetA,
        targetSizeBytes: 40000000,
        fileName: 'JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff',
        sizeBytes: 1500000,
        sha256: _shaPatchA,
        canonicalUrl: _deltaCanonicalUrl,
      ),
    ],
  );
}

void main() {
  group('DeltaPatchEntry & AppRelease.findDeltaFor', () {
    test('parses valid manifest entry and normalizes sha256 prefixes', () {
      final entry = DeltaPatchEntry.tryFromManifestJson(
        <String, dynamic>{
          'abi': 'arm64-v8a',
          'baseTag': 'v1.2.0',
          'baseVersion': '1.2.0',
          'baseSha256': 'sha256:${_shaBaseA.toUpperCase()}',
          'baseSize': 39000000,
          'targetSha256': _shaTargetA,
          'targetSize': 40000000,
          'fileName': 'JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff',
          'size': 1500000,
          'sha256': 'sha256:$_shaPatchA',
        },
        targetTag: 'v1.2.2',
        trustedRepoBaseUrl:
            'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download',
      );
      expect(entry, isNotNull);
      expect(entry!.baseSha256, _shaBaseA);
      expect(entry.sha256, _shaPatchA);
      expect(entry.canonicalUrl, _deltaCanonicalUrl);
    });

    test('rejects non-hdiff fileName or non-positive sizes', () {
      expect(
        DeltaPatchEntry.tryFromManifestJson(
          <String, dynamic>{
            'abi': 'arm64-v8a',
            'baseTag': 'v1.2.0',
            'baseSha256': _shaBaseA,
            'baseSize': 39000000,
            'targetSha256': _shaTargetA,
            'targetSize': 40000000,
            'fileName': 'evil.apk',
            'size': 1500000,
            'sha256': _shaPatchA,
          },
          targetTag: 'v1.2.2',
          trustedRepoBaseUrl: 'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download',
        ),
        isNull,
      );
    });

    test('findDeltaFor enforces baseSha256, abi, and targetSha256', () {
      final release = _releaseWithDelta();
      expect(
        release.findDeltaFor(
          baseSha256: 'sha256:$_shaBaseA',
          abi: 'arm64-v8a',
          targetSha256: _shaTargetA,
        ),
        isNotNull,
      );
      expect(
        release.findDeltaFor(
          baseSha256: _shaBaseA,
          abi: 'armeabi-v7a',
          targetSha256: _shaTargetA,
        ),
        isNull,
      );
      expect(
        release.findDeltaFor(
          baseSha256: _shaOther,
          abi: 'arm64-v8a',
          targetSha256: _shaTargetA,
        ),
        isNull,
      );
      expect(
        release.findDeltaFor(
          baseSha256: _shaBaseA,
          abi: 'arm64-v8a',
          targetSha256: _shaOther,
        ),
        isNull,
      );
    });
  });

  group('GitHubReleaseUpdateSource delta-manifest handling', () {
    test(
      'loads matching delta patches when delta-manifest.json is valid',
      () async {
        final adapter = MockHttpClientAdapter();
        adapter.registerJson(
          'GET',
          '/repos/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
          _releasePayload(),
        );
        adapter.registerJson(
          'GET',
          '/https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json',
          _validManifest(),
        );
        final release = await _sourceFor(adapter).fetchLatestRelease();
        expect(release.deltaPatches, hasLength(1));
        expect(
          release.deltaPatches.first.fileName,
          'JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff',
        );
      },
    );

    test(
      'fails open to empty deltaPatches when manifest fails or is corrupt',
      () async {
        final adapter = MockHttpClientAdapter();
        adapter.registerJson(
          'GET',
          '/repos/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
          _releasePayload(),
        );
        adapter.register(
          'GET',
          '/https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json',
          (_) async => ResponseBody.fromString('not-json', 500),
        );
        adapter.register(
          'GET',
          '/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json',
          (_) async => ResponseBody.fromString(jsonEncode('wrong-shape'), 200),
        );
        final release = await _sourceFor(adapter).fetchLatestRelease();
        expect(release.version, '1.2.2');
        expect(release.deltaPatches, isEmpty);
      },
    );

    test('fetches manifest from R2 first when r2-mirror.json marker is present and mirror fails', () async {
      final adapter = MockHttpClientAdapter();
      adapter.registerJson(
        'GET',
        '/repos/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
        _releasePayload(withR2Marker: true),
      );
      final manifestUrls = <String>[];
      adapter.register('GET', '/v1.2.2/delta-manifest.json', (request) async {
        manifestUrls.add(request.uri.toString());
        return ResponseBody.fromString('r2 boom', 500);
      });
      adapter.register(
        'GET',
        '/https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json',
        (request) async {
          manifestUrls.add(request.uri.toString());
          return ResponseBody.fromString(jsonEncode(_validManifest()), 200);
        },
      );
      final release = await _sourceFor(adapter).fetchLatestRelease();
      expect(release.deltaPatches, hasLength(1));
      expect(manifestUrls, <String>[
        'https://download.fhfanshu.xyz/v1.2.2/delta-manifest.json',
        'https://edgeone.gh-proxy.org/$_manifestCanonicalUrl',
      ]);
    });

    test('rejects manifest whose bytes mismatch asset digest and accepts next candidate', () async {
      final adapter = MockHttpClientAdapter();
      adapter.registerJson(
        'GET',
        '/repos/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
        _releasePayload(
          withR2Marker: true,
          manifestDigest: _manifestSha256(_validManifest()),
        ),
      );
      var r2Calls = 0;
      adapter.register('GET', '/v1.2.2/delta-manifest.json', (_) async {
        r2Calls++;
        // R2 返回内容被篡改：字节摘要与发布资产 digest 不符，必须拒绝并
        // 继续尝试下一个候选源。
        return ResponseBody.fromString('{"tampered":true}', 200);
      });
      adapter.registerJson(
        'GET',
        '/https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json',
        _validManifest(),
      );
      final release = await _sourceFor(adapter).fetchLatestRelease();
      expect(r2Calls, 1);
      expect(release.deltaPatches, hasLength(1));
    });

    test('never tries R2 manifest URL when marker asset is absent', () async {
      final adapter = MockHttpClientAdapter();
      adapter.registerJson(
        'GET',
        '/repos/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
        _releasePayload(),
      );
      adapter.registerJson(
        'GET',
        '/https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json',
        _validManifest(),
      );
      final release = await _sourceFor(adapter).fetchLatestRelease();
      expect(release.deltaPatches, hasLength(1));
      expect(
        adapter.requestLog.any(
          (line) => line == 'GET /v1.2.2/delta-manifest.json',
        ),
        isFalse,
      );
    });

    test(
      'zero-patch manifest yields empty deltaPatches without throwing',
      () async {
        final adapter = MockHttpClientAdapter();
        adapter.registerJson(
          'GET',
          '/repos/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
          _releasePayload(),
        );
        adapter.registerJson(
          'GET',
          '/https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/v1.2.2/delta-manifest.json',
          <String, dynamic>{
            'schema': 1,
            'targetTag': 'v1.2.2',
            'patches': <Map<String, dynamic>>[],
          },
        );
        final release = await _sourceFor(adapter).fetchLatestRelease();
        expect(release.version, '1.2.2');
        expect(release.deltaPatches, isEmpty);
      },
    );
  });

  group('ApkUpdateUrlPolicy delta URL rules', () {
    test('keeps isTrustedDownloadUrl APK-only while allowing .hdiff via allowDeltaPatch', () {
      expect(
        ApkUpdateUrlPolicy.isTrustedDownloadUrl(_deltaCanonicalUrl),
        isFalse,
      );
      expect(
        ApkUpdateUrlPolicy.isTrustedDeltaDownloadUrl(_deltaCanonicalUrl),
        isTrue,
      );
      expect(
        ApkUpdateUrlPolicy.isTrustedDeltaDownloadUrl(
          'https://edgeone.gh-proxy.org/$_deltaCanonicalUrl',
        ),
        isTrue,
      );
      expect(
        ApkUpdateUrlPolicy.isTrustedDeltaDownloadUrl(
          'https://download.fhfanshu.xyz/v1.2.2/JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff',
        ),
        isTrue,
      );
      expect(
        ApkUpdateUrlPolicy.isTrustedDeltaDownloadUrl(
          'https://download.fhfanshu.xyz/v1.2.2/../patch.hdiff',
        ),
        isFalse,
      );
      expect(
        ApkUpdateUrlPolicy.isTrustedDeltaDownloadUrl(
          'https://download.fhfanshu.xyz/v1.2.2/patch.zip',
        ),
        isFalse,
      );
    });
  });

  group('ApkUpdateRequest delta attachment & fallbacks', () {
    test(
      'attaches deltaSources in route order when InstalledApkInfo matches',
      () {
        final req = ApkUpdateRequest.tryCreate(
          _releaseWithDelta(r2Available: true),
          abi: 'arm64-v8a',
          route: ApkDownloadRoute.auto,
          installedInfo: const InstalledApkInfo(
            versionCode: 2070,
            versionName: '1.2.0',
            abi: 'arm64-v8a',
            baseApkSha256: _shaBaseA,
            isSplitApk: false,
          ),
        );
        expect(req, isNotNull);
        expect(req!.hasDelta, isTrue);
        expect(
          req.deltaSources.map((s) => s.source).toList(),
          <ApkDownloadSource>[ApkDownloadSource.r2, ApkDownloadSource.edgeone],
        );
        final map = req.toPlatformMap();
        expect(
          map['deltaFileName'],
          'JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff',
        );
        expect(map['deltaSizeBytes'], 1500000);
        expect(map['deltaSha256'], _shaPatchA);
        expect(map['baseSha256'], _shaBaseA);
        expect((map['deltaSources'] as List).length, 2);
      },
    );

    test('falls back cleanly to full APK when device uses split APKs or mismatched sha', () {
      final splitReq = ApkUpdateRequest.tryCreate(
        _releaseWithDelta(),
        abi: 'arm64-v8a',
        route: ApkDownloadRoute.auto,
        installedInfo: const InstalledApkInfo(
          versionCode: 2070,
          abi: 'arm64-v8a',
          baseApkSha256: _shaBaseA,
          isSplitApk: true,
        ),
      );
      expect(splitReq, isNotNull);
      expect(splitReq!.hasDelta, isFalse);
      expect(splitReq.toPlatformMap().containsKey('deltaSources'), isFalse);

      final mismatchReq = ApkUpdateRequest.tryCreate(
        _releaseWithDelta(),
        abi: 'arm64-v8a',
        route: ApkDownloadRoute.auto,
        installedInfo: const InstalledApkInfo(
          versionCode: 2069,
          abi: 'arm64-v8a',
          baseApkSha256: _shaOther,
          isSplitApk: false,
        ),
      );
      expect(mismatchReq, isNotNull);
      expect(mismatchReq!.hasDelta, isFalse);
    });

    test('controller.startDownload fetches installedApkInfo and forwards delta request', () async {
      final transport = FakeApkUpdateTransport()
        ..installedApkInfo = const InstalledApkInfo(
          versionCode: 2070,
          versionName: '1.2.0',
          abi: 'arm64-v8a',
          baseApkSha256: _shaBaseA,
          isSplitApk: false,
        )
        ..startResult = const ApkUpdateState(
          phase: ApkUpdatePhase.downloading,
          version: '1.2.2',
          releaseTag: 'v1.2.2',
          bytesDownloaded: 100,
          totalBytes: 1500000,
          source: ApkDownloadSource.delta,
        );

      final controller = fakeApkUpdateController(transport);
      addTearDown(controller.debugReset);

      await controller.startDownload(
        _releaseWithDelta(),
        route: ApkDownloadRoute.auto,
      );

      expect(transport.startCalls, 1);
      expect(transport.lastRequest?.hasDelta, isTrue);
      expect(controller.state.value.source, ApkDownloadSource.delta);

      final patchingState = ApkUpdateStateCodec.fromNative(<String, Object?>{
        'phase': 'patching',
        'version': '1.2.2',
        'releaseTag': 'v1.2.2',
        'source': 'delta',
      });
      expect(patchingState.phase, ApkUpdatePhase.patching);
      expect(patchingState.phase.isActive, isTrue);
      expect(describeManagedUpdateProgress(patchingState), '正在合成增量安装包…');
    });
  });
}
