import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/json_parsers.dart';
import '../network/jm_http_adapter.dart';
import 'app_version.dart';
import 'file_hash.dart';
import 'update_installer.dart';
import 'update_models.dart';

class ManifestFetchResult {
  const ManifestFetchResult({
    required this.manifest,
    required this.sourceHost,
  });

  final UpdateManifest manifest;
  final String sourceHost;
}

class UpdateService {
  UpdateService({
    String? proxyAddress,
    String? dohProviderName,
    this._cfOptimizeEnabled = true,
    List<String>? manifestUrls,
    Dio? dio,
  })  : _manifestUrls = manifestUrls ?? AppVersionInfo.manifestUrls,
        _proxyAddress = proxyAddress ?? '',
        _dohProviderName = dohProviderName ?? 'system',
        _ownsAdapter = dio == null,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
                sendTimeout: const Duration(seconds: 10),
                validateStatus: (_) => true,
              ),
            ) {
    if (_ownsAdapter) {
      configureDioPlatformAdapter(
        _dio,
        proxyAddress: _proxyAddress,
        dohProviderName: _dohProviderName,
        cfOptimizeEnabled: _cfOptimizeEnabled,
      );
    }
  }

  final Dio _dio;
  final List<String> _manifestUrls;
  final bool _ownsAdapter;
  String _proxyAddress;
  String _dohProviderName;
  bool _cfOptimizeEnabled;

  void updateProxy(String proxyAddress) {
    _proxyAddress = proxyAddress.trim();
    if (!_ownsAdapter) return;
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  void updateDohProvider(String dohProviderName) {
    _dohProviderName = dohProviderName.trim();
    if (!_ownsAdapter) return;
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  void updateCfOptimizeEnabled(bool enabled) {
    _cfOptimizeEnabled = enabled;
    if (!_ownsAdapter) return;
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  void resetConnectionPool() {
    if (!_ownsAdapter) return;
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  Future<ManifestFetchResult> fetchManifest() async {
    Object? lastError;
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    for (final rawUrl in _manifestUrls) {
      try {
        final uri = Uri.parse(rawUrl);
        final bustUri = uri.replace(
          queryParameters: {
            ...uri.queryParameters,
            't': ts.toString(),
          },
        );
        final resp = await _dio.get<String>(
          bustUri.toString(),
          options: Options(
            responseType: ResponseType.plain,
            headers: const {'Accept': 'application/json'},
          ),
        );
        if (resp.statusCode != 200 ||
            resp.data == null ||
            resp.data!.trim().isEmpty) {
          lastError = FormatException('HTTP ${resp.statusCode}');
          continue;
        }
        final decoded = jsonDecode(resp.data!);
        final manifest = UpdateManifest.fromJson(JsonParsers.asMap(decoded));
        if (manifest.latestVersion.isEmpty) {
          lastError = const FormatException('Invalid manifest version');
          continue;
        }
        return ManifestFetchResult(
          manifest: manifest,
          sourceHost: uri.host,
        );
      } catch (e) {
        lastError = e;
      }
    }

    throw Exception('无法获取更新信息：$lastError');
  }

  Future<String> downloadAndVerifyPackage({
    required UpdateDownloadAsset asset,
    required String savePath,
    required PlatformUpdateInstaller installer,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final urls = asset.allUrls;
    if (urls.isEmpty) {
      throw Exception('未找到可用的安装包下载地址');
    }

    if (asset.sha256.isNotEmpty) {
      final existingHash = await sha256HexOfFileIfExists(savePath);
      if (existingHash != null && existingHash == asset.sha256.toLowerCase()) {
        onProgress(asset.size, asset.size);
        return savePath;
      }
    }

    Object? lastError;
    for (final url in urls) {
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
          message: '下载已取消',
        );
      }
      try {
        final actualSha = await downloadUrlToFileAndHash(
          dio: _dio,
          url: url,
          savePath: savePath,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        if (asset.sha256.isNotEmpty &&
            actualSha != asset.sha256.toLowerCase()) {
          await installer.deleteFileIfExists(savePath);
          lastError = FormatException(
            '安装包 SHA-256 校验失败（预期 ${asset.sha256.substring(0, 8)}，实际 ${actualSha.substring(0, 8)}）',
          );
          continue;
        }
        return savePath;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }

    throw Exception('下载失败：$lastError');
  }

  Future<Uint8List?> fetchVerifiedHotAsset(HotAssetEntry entry) async {
    if (entry.url.isEmpty) return null;
    try {
      final resp = await _dio.get<List<int>>(
        entry.url,
        options: Options(responseType: ResponseType.bytes),
      );
      if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
        return null;
      }
      final bytes = Uint8List.fromList(resp.data!);
      if (entry.sha256.isNotEmpty) {
        final actual = sha256HexOfBytes(bytes);
        if (actual != entry.sha256.toLowerCase()) {
          return null;
        }
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
