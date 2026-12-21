import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/storage/cache_service.dart';
import '../../core/update/app_version.dart';
import '../../core/update/update_models.dart';
import '../../core/widgets/hot_asset_image.dart';

class UpdateDialogHost {
  UpdateDialogHost._();

  static bool _isShowing = false;

  static Future<void> show(BuildContext context) async {
    if (_isShowing) return;
    _isShowing = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _UpdateDialog(),
      );
    } finally {
      _isShowing = false;
    }
  }

  static Future<void> showNotice(
    BuildContext context, {
    required RemoteNotice notice,
    required VoidCallback onAcknowledge,
  }) async {
    if (_isShowing || !notice.isActive) return;
    _isShowing = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(notice.title.isNotEmpty ? notice.title : '公告'),
          content: SingleChildScrollView(child: Text(notice.message)),
          actions: [
            FilledButton(
              onPressed: () {
                onAcknowledge();
                Navigator.of(ctx).pop();
              },
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } finally {
      _isShowing = false;
    }
  }
}

class _UpdateDialog extends ConsumerWidget {
  const _UpdateDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateProvider);
    final manifest = state.manifest;
    final theme = Theme.of(context);

    if (manifest == null) {
      return const SizedBox.shrink();
    }

    final isForce = manifest.forceUpdate ||
        manifest.minSupportedBuild > AppVersionInfo.currentBuildNumber;
    final isLocked = isForce ||
        state.stage == UpdateStage.downloading ||
        state.stage == UpdateStage.verifying ||
        state.stage == UpdateStage.installing ||
        state.stage == UpdateStage.restarting;

    final assetSize = state.selectedAsset?.size ?? 0;
    final title =
        manifest.title.isNotEmpty ? manifest.title : '发现新版本';
    final notes = manifest.changelog.isNotEmpty
        ? manifest.changelog
        : const ['性能优化与问题修复'];

    return PopScope(
      canPop: !isLocked,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: theme.colorScheme.outline),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: const HotAssetImage(
                        assetKey: 'app_icon',
                        fallbackAssetPath: 'assets/icon/app_icon.png',
                        width: 40,
                        height: 40,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'v${AppVersionInfo.currentVersion} → v${manifest.latestVersion}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.primary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              if (assetSize > 0)
                                Text(
                                  formatBytes(assetSize),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 190),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < notes.length; i++) ...[
                          if (i > 0) const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Container(
                                  width: 4,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  notes[i],
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.45,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (state.stage == UpdateStage.downloading ||
                    state.stage == UpdateStage.verifying ||
                    state.stage == UpdateStage.installing ||
                    state.stage == UpdateStage.restarting) ...[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: state.stage == UpdateStage.downloading &&
                              state.totalBytes > 0
                          ? state.downloadProgress
                          : null,
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.stage == UpdateStage.downloading
                              ? '正在下载 ${(state.downloadProgress * 100).toStringAsFixed(0)}%'
                              : (state.statusMessage ?? '处理中...'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (state.stage == UpdateStage.downloading &&
                          state.totalBytes > 0)
                        Text(
                          '${formatBytes(state.receivedBytes)} / ${formatBytes(state.totalBytes)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: theme.colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ] else if (state.stage == UpdateStage.permissionRequired &&
                    state.statusMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    state.statusMessage!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ] else if (state.stage == UpdateStage.available &&
                    state.statusMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    state.statusMessage!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ] else if (state.stage == UpdateStage.error &&
                    state.errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    state.errorMessage!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                _buildActions(context, ref, state, isForce: isForce),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActions(
    BuildContext context,
    WidgetRef ref,
    UpdateState state, {
    required bool isForce,
  }) {
    final notifier = ref.read(updateProvider.notifier);

    if (state.stage == UpdateStage.downloading) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          OutlinedButton(
            onPressed: notifier.cancelDownload,
            child: const Text('取消'),
          ),
        ],
      );
    }

    if (state.stage == UpdateStage.verifying ||
        state.stage == UpdateStage.installing ||
        state.stage == UpdateStage.restarting) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FilledButton(
            onPressed: null,
            child: Text(
              state.stage == UpdateStage.restarting ? '正在重启...' : '准备安装...',
            ),
          ),
        ],
      );
    }

    if (state.stage == UpdateStage.permissionRequired) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [
          if (!isForce)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('稍后'),
            ),
          FilledButton(
            onPressed: notifier.downloadAndInstallUpdate,
            child: const Text('继续安装'),
          ),
        ],
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!isForce)
            TextButton(
              onPressed: () async {
                await notifier.ignoreCurrentUpdate();
                if (context.mounted) Navigator.of(context).pop();
              },
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('忽略此版', style: TextStyle(fontSize: 12.5)),
            ),
          if (!isForce)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: const Text('稍后'),
            ),
          FilledButton(
            onPressed: notifier.downloadAndInstallUpdate,
            child: Text(state.stage == UpdateStage.error ? '重试' : '立即更新'),
          ),
        ],
      ),
    );
  }
}
