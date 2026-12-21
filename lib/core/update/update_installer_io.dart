import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'update_installer.dart';

PlatformUpdateInstaller createPlatformInstaller() => _IoUpdateInstaller();

class _IoUpdateInstaller implements PlatformUpdateInstaller {
  static const _channel = MethodChannel('com.litejm.litejm/updater');

  @override
  bool get supportsInAppInstall => Platform.isAndroid || Platform.isWindows;

  @override
  Future<List<String>> preferredDownloadKeys() async {
    if (Platform.isAndroid) {
      try {
        final abi = await _channel.invokeMethod<String>('getPrimaryAbi') ?? '';
        if (abi.toLowerCase().contains('arm64')) {
          return const ['android_arm64', 'android_universal'];
        }
      } catch (_) {}
      return const ['android_universal', 'android_arm64'];
    }
    if (Platform.isWindows) {
      final writable = await _isCurrentExeDirWritable();
      if (writable) {
        return const ['windows_portable', 'windows_setup'];
      }
      return const ['windows_setup', 'windows_portable'];
    }
    return const [];
  }

  Future<bool> _isCurrentExeDirWritable() async {
    try {
      final dir = File(Platform.resolvedExecutable).parent;
      final probe = File(
        p.join(
          dir.path,
          '.litejm_write_test_${DateTime.now().millisecondsSinceEpoch}',
        ),
      );
      await probe.writeAsString('ok');
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> prepareUpdateFilePath(String fileName) async {
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final cacheBase = await getApplicationCacheDirectory();
    final dir = Directory(p.join(cacheBase.path, 'updates'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return p.join(dir.path, safeName);
  }

  @override
  Future<void> deleteFileIfExists(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  @override
  Future<InstallOutcome> installPackage({
    required String filePath,
    required String assetKey,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const FileSystemException('安装包文件不存在');
    }

    if (Platform.isAndroid) {
      final res = await _channel.invokeMethod<String>(
        'installApk',
        {'path': file.absolute.path},
      );
      if (res == 'permission_required') {
        return const InstallOutcome(
          type: InstallOutcomeType.permissionRequired,
          message: '请在系统设置中允许安装未知应用，返回后点击继续安装',
        );
      }
      return const InstallOutcome(
        type: InstallOutcomeType.launched,
        message: '已调起系统安装程序',
      );
    }

    if (Platform.isWindows) {
      if (filePath.toLowerCase().endsWith('.zip')) {
        await _launchWindowsPortableUpdater(file.absolute.path);
        return const InstallOutcome(
          type: InstallOutcomeType.restarting,
          message: '正在替换程序文件并自动重启...',
        );
      }
      if (filePath.toLowerCase().endsWith('.exe')) {
        await Process.start(
          file.absolute.path,
          const ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
          mode: ProcessStartMode.detached,
        );
        return const InstallOutcome(
          type: InstallOutcomeType.restarting,
          message: '已启动更新安装程序...',
        );
      }
    }

    return const InstallOutcome(
      type: InstallOutcomeType.unsupported,
      message: '当前平台暂不支持应用内自动安装',
    );
  }

  Future<void> _launchWindowsPortableUpdater(String zipPath) async {
    final exePath = File(Platform.resolvedExecutable).absolute.path;
    final installDir = File(exePath).parent.path;
    final tempDir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final stageDir = p.join(tempDir.path, 'litejm_stage_$stamp');
    final scriptPath = p.join(tempDir.path, 'litejm_apply_$stamp.ps1');

    String esc(String s) => s.replaceAll("'", "''");

    final script = '''
\$ErrorActionPreference = 'Stop'
\$targetPid = $pid
\$zipPath = '${esc(zipPath)}'
\$stageDir = '${esc(stageDir)}'
\$installDir = '${esc(installDir)}'
\$exePath = '${esc(exePath)}'

try {
  Wait-Process -Id \$targetPid -Timeout 30 -ErrorAction SilentlyContinue
} catch {}
Start-Sleep -Milliseconds 600

if (Test-Path \$stageDir) {
  Remove-Item -LiteralPath \$stageDir -Recurse -Force -ErrorAction SilentlyContinue
}
Expand-Archive -LiteralPath \$zipPath -DestinationPath \$stageDir -Force

\$srcRoot = \$stageDir
\$items = Get-ChildItem -LiteralPath \$stageDir
if (\$items.Count -eq 1 -and \$items[0].PSIsContainer) {
  \$nestedExe = Join-Path \$items[0].FullName (Split-Path \$exePath -Leaf)
  if (Test-Path \$nestedExe) {
    \$srcRoot = \$items[0].FullName
  }
}

Get-ChildItem -LiteralPath \$srcRoot -Force | ForEach-Object {
  Copy-Item -LiteralPath \$_.FullName -Destination \$installDir -Recurse -Force
}

Start-Process -FilePath \$exePath -WorkingDirectory \$installDir

Remove-Item -LiteralPath \$stageDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath \$zipPath -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath \$MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
''';

    await File(scriptPath).writeAsBytes(
      <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(script)],
      flush: true,
    );
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptPath,
      ],
      mode: ProcessStartMode.detached,
    );
  }

  Future<Directory> _hotAssetsDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'hot_assets'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String _safeAssetKey(String key) =>
      key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  @override
  Future<Uint8List?> readHotAsset(String key) async {
    try {
      final dir = await _hotAssetsDir();
      final file = File(p.join(dir.path, '${_safeAssetKey(key)}.bin'));
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        return bytes.isEmpty ? null : bytes;
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> writeHotAsset(String key, Uint8List bytes) async {
    try {
      final dir = await _hotAssetsDir();
      final file = File(p.join(dir.path, '${_safeAssetKey(key)}.bin'));
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {}
  }

  @override
  Future<void> exitForRestart() async {
    await Future<void>.delayed(const Duration(milliseconds: 280));
    exit(0);
  }
}
