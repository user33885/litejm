import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/user_models.dart';
import '../../core/update/app_version.dart';
import '../../core/update/update_models.dart';
import '../../core/widgets/hot_asset_image.dart';
import '../update/update_dialog.dart';

class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  bool _obscurePass = true;
  bool _loggingIn = false;
  bool _checkingIn = false;
  String? _dailyStatus;
  String? _loginError;

  @override
  void dispose() {
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  Future<void> _submitLogin() async {
    final u = _userController.text.trim();
    final p = _passController.text;
    if (u.isEmpty || p.isEmpty) {
      setState(() => _loginError = '请输入用户名和密码');
      return;
    }
    setState(() {
      _loggingIn = true;
      _loginError = null;
    });
    try {
      await ref.read(authProvider.notifier).login(username: u, password: p);
      if (!mounted) return;
      _passController.clear();
      setState(() => _loggingIn = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('登录成功')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loggingIn = false;
        _loginError = e.toString();
      });
    }
  }

  Future<void> _performDailyCheckIn(UserProfile user) async {
    if (_checkingIn) return;
    setState(() => _checkingIn = true);
    try {
      final res =
          await ref.read(jmApiClientProvider).dailyCheckIn(userId: user.uid);
      if (!mounted) return;
      setState(() {
        _checkingIn = false;
        _dailyStatus = res.message;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(res.message)));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingIn = false;
        _dailyStatus = e.toString();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _handleUpdateAction() async {
    final current = ref.read(updateProvider);
    if (current.hasUpdate && current.manifest != null) {
      await UpdateDialogHost.show(context);
      return;
    }

    await ref.read(updateProvider.notifier).checkForUpdates(silent: false);
    if (!mounted) return;
    final next = ref.read(updateProvider);
    if (next.hasUpdate && next.manifest != null) {
      await UpdateDialogHost.show(context);
    } else if (next.stage == UpdateStage.error && next.errorMessage != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(next.errorMessage!)));
    } else if (next.stage == UpdateStage.upToDate) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已是最新版本')),
      );
    }
  }

  void _copyRepoUrl() {
    unawaited(Clipboard.setData(const ClipboardData(text: AppVersionInfo.repoUrl)));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已复制开源地址')));
  }

  Future<void> _openRepoUrl() async {
    final opened =
        await ref.read(externalLinkOpenerProvider)(AppVersionInfo.repoUrl);
    if (!mounted) return;
    if (!opened) {
      unawaited(
        Clipboard.setData(const ClipboardData(text: AppVersionInfo.repoUrl)),
      );
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('已复制开源地址，请在浏览器打开')),
        );
    }
  }

  Future<void> _showGroupQrDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final maxImgHeight =
            (MediaQuery.sizeOf(ctx).height * 0.65).clamp(180.0, 520.0);
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 20,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: theme.colorScheme.outline),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '加入群聊',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded, size: 20),
                        visualDensity: VisualDensity.compact,
                        tooltip: '关闭',
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxImgHeight),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: HotAssetImage(
                        assetKey: 'group_qr',
                        fallbackAssetPath: 'assets/images/group_qr.jpg',
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.broken_image_outlined,
                                size: 32,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '二维码加载失败',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider);
    final domainManager = ref.watch(domainManagerProvider);
    final settings = ref.watch(settingsProvider);
    final updateState = ref.watch(updateProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的'),
        actions: [
          IconButton(
            onPressed: () => context.push('/settings'),
            icon: const Icon(Icons.tune_rounded, size: 20),
            tooltip: '设置',
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (user == null)
                _buildLoginCard(theme)
              else
                _buildProfileCard(theme, user),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.speed_rounded, size: 20),
                      title: const Text('网络线路'),
                      subtitle: Text(
                        domainManager.activeApiDomain,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/settings'),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      leading: const Icon(
                        Icons.collections_bookmark_outlined,
                        size: 20,
                      ),
                      title: const Text('阅读历史与缓存'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.go('/shelf'),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      leading: const Icon(Icons.groups_outlined, size: 20),
                      title: const Text('加入群聊'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _showGroupQrDialog(context),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      leading: const Icon(Icons.code_rounded, size: 20),
                      title: const Text('开源地址'),
                      subtitle: const Text(
                        AppVersionInfo.repoDisplayHost,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: _copyRepoUrl,
                            icon: const Icon(
                              Icons.content_copy_rounded,
                              size: 17,
                            ),
                            visualDensity: VisualDensity.compact,
                            tooltip: '复制开源地址',
                          ),
                          const Icon(Icons.open_in_new_rounded, size: 18),
                        ],
                      ),
                      onTap: _openRepoUrl,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _buildUpdateCard(theme, settings, updateState),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoginCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.person_outline_rounded,
                  size: 22,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  '登录',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _userController,
              decoration: const InputDecoration(
                labelText: '用户名 / 邮箱',
                prefixIcon: Icon(Icons.badge_outlined, size: 19),
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passController,
              obscureText: _obscurePass,
              decoration: InputDecoration(
                labelText: '密码',
                prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
                suffixIcon: IconButton(
                  onPressed: () =>
                      setState(() => _obscurePass = !_obscurePass),
                  icon: Icon(
                    _obscurePass
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 19,
                  ),
                ),
              ),
              onSubmitted: (_) => _submitLogin(),
            ),
            if (_loginError != null) ...[
              const SizedBox(height: 10),
              Text(
                _loginError!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _loggingIn ? null : _submitLogin,
                child: _loggingIn
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('登录'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileCard(ThemeData theme, UserProfile user) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor:
                      theme.colorScheme.primary.withValues(alpha: 0.16),
                  child: Text(
                    user.username.isNotEmpty
                        ? user.username.substring(0, 1).toUpperCase()
                        : 'U',
                    style: TextStyle(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'UID ${user.uid} · Lv.${user.level} ${user.levelName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton(
                  onPressed: () => ref.read(authProvider.notifier).logout(),
                  child: const Text('退出登录'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _StatCell(label: 'JCoin', value: '${user.coin}'),
                _StatCell(
                  label: '收藏额度',
                  value: '${user.albumFavorites}/${user.albumFavoritesMax}',
                ),
                _StatCell(label: '经验值', value: '${user.exp}'),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '每日签到',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (_dailyStatus != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          _dailyStatus!,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed:
                      _checkingIn ? null : () => _performDailyCheckIn(user),
                  icon: _checkingIn
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.task_alt_rounded, size: 17),
                  label: const Text('签到'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateCard(
    ThemeData theme,
    AppSettingsData settings,
    UpdateState updateState,
  ) {
    final hasUpdate = updateState.hasUpdate && updateState.manifest != null;
    final latestVer = updateState.manifest?.latestVersion ?? '';
    final statusText = switch (updateState.stage) {
      UpdateStage.checking => '正在检查更新...',
      UpdateStage.downloading =>
        '正在下载 ${(updateState.downloadProgress * 100).toStringAsFixed(0)}%',
      UpdateStage.verifying => '校验安装包...',
      UpdateStage.installing => '正在安装...',
      UpdateStage.restarting => '正在重启...',
      UpdateStage.permissionRequired => '等待授予安装权限',
      UpdateStage.available => '发现新版本 v$latestVer',
      UpdateStage.upToDate => '已是最新版本',
      UpdateStage.error => '检查失败',
      _ => 'v${AppVersionInfo.currentVersion}',
    };

    return Card(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                Icon(
                  Icons.system_update_outlined,
                  size: 20,
                  color: hasUpdate
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '更新',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: hasUpdate
                        ? theme.colorScheme.primary.withValues(alpha: 0.14)
                        : theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    hasUpdate ? 'v$latestVer' : 'v${AppVersionInfo.currentVersion}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: hasUpdate
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(indent: 16, endIndent: 16),
          SwitchListTile(
            title: const Text('自动检查更新'),
            value: settings.autoCheckUpdate,
            onChanged: (v) =>
                ref.read(settingsProvider.notifier).setAutoCheckUpdate(v),
          ),
          const Divider(indent: 16, endIndent: 16),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: hasUpdate
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (hasUpdate)
                  FilledButton(
                    onPressed: _handleUpdateAction,
                    child: const Text('立即更新'),
                  )
                else
                  OutlinedButton(
                    onPressed:
                        updateState.isBusy ? null : _handleUpdateAction,
                    child: updateState.stage == UpdateStage.checking
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('检查更新'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
