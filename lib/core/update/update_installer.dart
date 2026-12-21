import 'dart:typed_data';

import 'update_installer_web.dart'
    if (dart.library.io) 'update_installer_io.dart' as impl;

enum InstallOutcomeType {
  launched,
  restarting,
  permissionRequired,
  unsupported,
}

class InstallOutcome {
  const InstallOutcome({
    required this.type,
    required this.message,
  });

  final InstallOutcomeType type;
  final String message;
}

abstract class PlatformUpdateInstaller {
  bool get supportsInAppInstall;

  Future<List<String>> preferredDownloadKeys();

  Future<String> prepareUpdateFilePath(String fileName);

  Future<void> deleteFileIfExists(String path);

  Future<InstallOutcome> installPackage({
    required String filePath,
    required String assetKey,
  });

  Future<Uint8List?> readHotAsset(String key);

  Future<void> writeHotAsset(String key, Uint8List bytes);

  Future<void> exitForRestart();
}

PlatformUpdateInstaller createPlatformUpdateInstaller() =>
    impl.createPlatformInstaller();
