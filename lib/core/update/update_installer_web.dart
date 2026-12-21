import 'dart:typed_data';

import 'update_installer.dart';

PlatformUpdateInstaller createPlatformInstaller() => _WebUpdateInstaller();

class _WebUpdateInstaller implements PlatformUpdateInstaller {
  final Map<String, Uint8List> _memAssets = {};

  @override
  bool get supportsInAppInstall => false;

  @override
  Future<List<String>> preferredDownloadKeys() async => const [
        'android_arm64',
        'android_universal',
        'windows_portable',
        'windows_setup',
      ];

  @override
  Future<String> prepareUpdateFilePath(String fileName) async => fileName;

  @override
  Future<void> deleteFileIfExists(String path) async {}

  @override
  Future<InstallOutcome> installPackage({
    required String filePath,
    required String assetKey,
  }) async {
    return const InstallOutcome(
      type: InstallOutcomeType.unsupported,
      message: '浏览器预览模式不支持直接安装，请使用 Android 或 Windows 客户端',
    );
  }

  @override
  Future<Uint8List?> readHotAsset(String key) async => _memAssets[key];

  @override
  Future<void> writeHotAsset(String key, Uint8List bytes) async {
    _memAssets[key] = bytes;
  }

  @override
  Future<void> exitForRestart() async {}
}
