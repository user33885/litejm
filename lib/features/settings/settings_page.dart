import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/user_models.dart';
import '../../core/network/cloudflare_ip_optimizer.dart';
import '../../core/network/domain_manager.dart';
import '../../core/network/jm_config.dart';
import '../../core/network/network_monitor.dart';
import '../../core/storage/cache_service.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  List<DomainProbeResult> _apiProbes = const [];
  List<DomainProbeResult> _imgProbes = const [];
  bool _probingApi = false;
  bool _probingImg = false;
  bool _probingCf = false;
  bool _discovering = false;
  bool _testingProxy = false;
  int _cacheBytes = 0;

  late final TextEditingController _proxyController;
  late final TextEditingController _mirrorController;
  late final CloudflareIpOptimizerCore _cfOptimizer;

  void _onCfOptimizerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _proxyController = TextEditingController(text: settings.proxyAddress);
    _mirrorController = TextEditingController(text: settings.customImageMirror);
    _cfOptimizer = ref.read(cloudflareOptimizerProvider);
    _cfOptimizer.addListener(_onCfOptimizerChanged);
    _refreshCacheSize();
  }

  @override
  void dispose() {
    _cfOptimizer.removeListener(_onCfOptimizerChanged);
    _proxyController.dispose();
    _mirrorController.dispose();
    super.dispose();
  }

  Future<void> _refreshCacheSize() async {
    final size = await ref.read(imageByteCacheProvider).totalBytes();
    if (!mounted) return;
    setState(() => _cacheBytes = size);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _discoverDomains() async {
    setState(() => _discovering = true);
    try {
      final list = await ref.read(domainManagerProvider).discoverApiDomains();
      if (!mounted) return;
      setState(() => _discovering = false);
      _snack(
        list.isNotEmpty ? '已更新 ${list.length} 个域名' : '未获取到新域名',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _discovering = false);
      _snack('发现失败：$e');
    }
  }

  Future<void> _probeApi() async {
    setState(() => _probingApi = true);
    try {
      final dm = ref.read(domainManagerProvider);
      final results = await dm.probeApiDomains(autoSelectFastest: true);
      if (!mounted) return;
      await ref
          .read(settingsProvider.notifier)
          .selectApiDomain(dm.activeApiDomain);
      setState(() {
        _apiProbes = results;
        _probingApi = false;
      });
      final okCount = results.where((r) => r.ok).length;
      _snack('测速完成：$okCount/${results.length} 可用');
    } catch (e) {
      if (!mounted) return;
      setState(() => _probingApi = false);
      _snack('测速失败：$e');
    }
  }

  Future<void> _probeImages() async {
    setState(() => _probingImg = true);
    try {
      final dm = ref.read(domainManagerProvider);
      final results = await dm.probeImageDomains(autoSelectFastest: true);
      if (!mounted) return;
      await ref
          .read(settingsProvider.notifier)
          .selectImageDomain(dm.activeImageDomain);
      setState(() {
        _imgProbes = results;
        _probingImg = false;
      });
      final okCount = results.where((r) => r.ok).length;
      _snack('测速完成：$okCount/${results.length} 可用');
    } catch (e) {
      if (!mounted) return;
      setState(() => _probingImg = false);
      _snack('测速失败：$e');
    }
  }

  Future<void> _testProxyConnection() async {
    if (_testingProxy) return;
    setState(() => _testingProxy = true);
    try {
      if (!kIsWeb) {
        await ref
            .read(settingsProvider.notifier)
            .setProxyAddress(_proxyController.text);
      }
      final result = await ref.read(jmApiClientProvider).testConnectivity();
      if (!mounted) return;
      setState(() => _testingProxy = false);
      if (result.ok) {
        _snack('连接正常 · ${result.latencyMs} ms');
      } else {
        _snack('连接失败：${result.error ?? "请检查网络或代理"}');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _testingProxy = false);
      _snack('测试失败：$e');
    }
  }

  Future<void> _reprobeCloudflareIps() async {
    if (_probingCf || kIsWeb) return;
    setState(() => _probingCf = true);
    try {
      await ref.read(networkCoordinatorProvider).checkAndApply(force: true);
      final optimizer = ref.read(cloudflareOptimizerProvider);
      await optimizer.refresh(force: true);
      ref.read(jmHttpClientProvider).resetConnectionPool();
      ref.read(updateServiceProvider).resetConnectionPool();
      if (!mounted) return;
      final snap = optimizer.statusSnapshot();
      setState(() => _probingCf = false);
      if (snap.activeIp.isNotEmpty) {
        _snack(
          '优选完成：${snap.activeIp} · ${snap.activeLatencyMs} ms（${snap.healthyCount} 可用）',
        );
      } else {
        _snack('未找到更优节点，已保持默认解析');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _probingCf = false);
      _snack('优选失败：$e');
    }
  }

  String _formatCfSubtitle(bool enabled, CfOptimizerStatus snap) {
    if (kIsWeb) return '仅客户端支持直连优选';
    if (!enabled) return '已关闭';
    if (_probingCf || snap.isProbing) return '正在测速优选节点...';
    if (snap.activeIp.isNotEmpty) {
      return '${snap.activeIp} · ${snap.activeLatencyMs} ms（${snap.healthyCount} 可用）';
    }
    return '自动优选低延迟 Anycast 节点，适配 Wi-Fi 与蜂窝流量';
  }

  Future<void> _saveImageMirror(String value) async {
    final ok = await ref
        .read(settingsProvider.notifier)
        .setCustomImageMirror(value);
    if (!mounted) return;
    if (!ok) {
      _snack('反代地址格式无效');
      return;
    }
    final saved = ref.read(settingsProvider).customImageMirror;
    _mirrorController.text = saved;
    _snack(saved.isEmpty ? '已恢复直连图床' : '已保存图床反代');
  }

  Future<void> _addDomainDialog({required bool isApi}) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isApi ? '添加 API 域名' : '添加图床域名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: isApi ? 'www.example.com' : 'cdn.example.com',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty) return;

    final added = isApi
        ? await ref.read(settingsProvider.notifier).addCustomApiDomain(value)
        : await ref.read(settingsProvider.notifier).addCustomImageDomain(value);
    if (!mounted) return;
    if (!added) {
      _snack('域名格式无效');
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final dm = ref.watch(domainManagerProvider);
    final cfStatus = ref.watch(cloudflareOptimizerProvider).statusSnapshot();
    final netKind = ref.watch(networkCoordinatorProvider).currentNetwork.kind;
    final theme = Theme.of(context);

    final apiProbeMap = {for (final p in _apiProbes) p.domain: p};
    final imgProbeMap = {for (final p in _imgProbes) p.domain: p};

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const _GroupHeading('外观与阅读'),
              Card(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '主题',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<AppThemePreference>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: AppThemePreference.dark,
                                  label: Text('深色'),
                                ),
                                ButtonSegment(
                                  value: AppThemePreference.light,
                                  label: Text('浅色'),
                                ),
                                ButtonSegment(
                                  value: AppThemePreference.system,
                                  label: Text('自动'),
                                ),
                              ],
                              selected: {settings.themePreference},
                              onSelectionChanged: (set) => ref
                                  .read(settingsProvider.notifier)
                                  .setTheme(set.first),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    SwitchListTile(
                      title: const Text('封面隐私模糊'),
                      value: settings.privacyBlur,
                      onChanged: (_) => ref
                          .read(settingsProvider.notifier)
                          .togglePrivacyBlur(),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '阅读模式',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ReaderMode>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: ReaderMode.webtoon,
                                  label: Text('条漫'),
                                ),
                                ButtonSegment(
                                  value: ReaderMode.singlePage,
                                  label: Text('单页'),
                                ),
                              ],
                              selected: {settings.readerMode},
                              onSelectionChanged: (set) => ref
                                  .read(settingsProvider.notifier)
                                  .setReaderMode(set.first),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  '预加载页数',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              Text(
                                '${settings.preloadCount} 页',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: settings.preloadCount.toDouble(),
                            min: 1,
                            max: 8,
                            divisions: 7,
                            label: '${settings.preloadCount}',
                            onChanged: (v) => ref
                                .read(settingsProvider.notifier)
                                .setPreloadCount(v.round()),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const _GroupHeading('API 线路'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: _probingApi ? null : _probeApi,
                            icon: _probingApi
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.speed_rounded, size: 17),
                            label: const Text('测速'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _discovering ? null : _discoverDomains,
                            icon: const Icon(Icons.sync_rounded, size: 17),
                            label: const Text('刷新域名'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _addDomainDialog(isApi: true),
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: const Text('添加'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '${dm.activeApiDomain} · v${dm.appVersion}',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...dm.allApiDomains.map((domain) {
                        final probe = apiProbeMap[domain];
                        final learnedEma = dm.apiHealthFor(domain)?.emaLatencyMs ?? 0;
                        final isCustom = dm.customApiDomains.contains(domain);
                        final selected = dm.activeApiDomain == domain;
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            selected
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            size: 19,
                            color: selected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          title: Text(
                            domain,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (probe != null)
                                _LatencyBadge(probe: probe)
                              else if (learnedEma > 0)
                                _LearnedLatencyPill(latencyMs: learnedEma.round()),
                              if (isCustom)
                                IconButton(
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                  ),
                                  onPressed: () async {
                                    await ref
                                        .read(settingsProvider.notifier)
                                        .removeCustomApiDomain(domain);
                                    setState(() {});
                                  },
                                ),
                            ],
                          ),
                          onTap: () async {
                            await ref
                                .read(settingsProvider.notifier)
                                .selectApiDomain(domain);
                            setState(() {});
                          },
                        );
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const _GroupHeading('图床线路'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _probingImg ? null : _probeImages,
                            icon: _probingImg
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.image_search_rounded,
                                    size: 17,
                                  ),
                            label: const Text('测速'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _addDomainDialog(isApi: false),
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: const Text('添加'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ...dm.allImageDomains.map((domain) {
                        final probe = imgProbeMap[domain];
                        final learnedEma =
                            dm.imageHealthFor(domain)?.emaLatencyMs ?? 0;
                        final isCustom = dm.customImageDomains.contains(domain);
                        final selected = dm.activeImageDomain == domain;
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            selected
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            size: 19,
                            color: selected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          title: Text(
                            domain,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (probe != null)
                                _LatencyBadge(probe: probe)
                              else if (learnedEma > 0)
                                _LearnedLatencyPill(latencyMs: learnedEma.round()),
                              if (isCustom)
                                IconButton(
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                  ),
                                  onPressed: () async {
                                    await ref
                                        .read(settingsProvider.notifier)
                                        .removeCustomImageDomain(domain);
                                    setState(() {});
                                  },
                                ),
                            ],
                          ),
                          onTap: () async {
                            await ref
                                .read(settingsProvider.notifier)
                                .selectImageDomain(domain);
                            setState(() {});
                          },
                        );
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const _GroupHeading('网络加速'),
              Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      title: Text(
                        kIsWeb ? 'Cloudflare 优选直连（仅客户端）' : 'Cloudflare 优选直连',
                      ),
                      subtitle: Text(
                        _formatCfSubtitle(settings.cfOptimizeEnabled, cfStatus),
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      value: !kIsWeb && settings.cfOptimizeEnabled,
                      onChanged: kIsWeb
                          ? null
                          : (enabled) async {
                              await ref
                                  .read(settingsProvider.notifier)
                                  .setCfOptimizeEnabled(enabled);
                              if (mounted) setState(() {});
                            },
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: (kIsWeb ||
                                    !settings.cfOptimizeEnabled ||
                                    _probingCf)
                                ? null
                                : _reprobeCloudflareIps,
                            icon: _probingCf
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.bolt_rounded, size: 17),
                            label: const Text('重新优选'),
                          ),
                          if (!kIsWeb && netKind != NetworkKind.unknown)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest
                                    .withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '当前网络：${netKind.label}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            kIsWeb ? '加密 DNS (DoH · 仅客户端)' : '加密 DNS (DoH)',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: JmConfig.dohProviderOptions.map((opt) {
                              return ChoiceChip(
                                label: Text(opt.label),
                                selected: settings.dohProvider == opt.id,
                                onSelected: kIsWeb
                                    ? null
                                    : (_) async {
                                        await ref
                                            .read(settingsProvider.notifier)
                                            .setDohProvider(opt.id);
                                      },
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _proxyController,
                            enabled: !kIsWeb,
                            decoration: InputDecoration(
                              hintText: '127.0.0.1:7897 或 socks5://127.0.0.1:7897',
                              labelText: kIsWeb
                                  ? 'HTTP / SOCKS5 代理（仅客户端）'
                                  : 'HTTP / SOCKS5 代理',
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed: kIsWeb
                                    ? null
                                    : () async {
                                        await ref
                                            .read(settingsProvider.notifier)
                                            .setProxyAddress(
                                              _proxyController.text,
                                            );
                                        _snack('已保存代理');
                                      },
                                child: const Text('应用'),
                              ),
                              OutlinedButton.icon(
                                onPressed:
                                    _testingProxy ? null : _testProxyConnection,
                                icon: _testingProxy
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.network_check_rounded,
                                        size: 16,
                                      ),
                                label: const Text('测试连接'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _mirrorController,
                            decoration: const InputDecoration(
                              hintText: 'https://img-proxy.example.com',
                              labelText: '自定义图床反代（留空直连）',
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed: () =>
                                    _saveImageMirror(_mirrorController.text),
                                child: const Text('应用'),
                              ),
                              if (settings.customImageMirror.isNotEmpty)
                                OutlinedButton(
                                  onPressed: () => _saveImageMirror(''),
                                  child: const Text('清除'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const _GroupHeading('缓存'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.storage_outlined, size: 20),
                  title: const Text('本地缓存'),
                  subtitle: Text(
                    formatBytes(_cacheBytes),
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  trailing: OutlinedButton(
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('清理本地缓存'),
                          content: const Text('将清除图片缓存与离线缓存章节，是否继续？'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: const Text('清理'),
                            ),
                          ],
                        ),
                      );
                      if (ok != true || !mounted) return;
                      await ref.read(offlineCacheProvider.notifier).clearAll();
                      await _refreshCacheSize();
                      _snack('已清理缓存');
                    },
                    child: const Text('清理'),
                  ),
                ),
              ),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _LearnedLatencyPill extends StatelessWidget {
  const _LearnedLatencyPill({required this.latencyMs});

  final int latencyMs;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '$latencyMs ms',
        style: TextStyle(
          fontSize: 11,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _LatencyBadge extends StatelessWidget {
  const _LatencyBadge({required this.probe});

  final DomainProbeResult probe;

  @override
  Widget build(BuildContext context) {
    final color = probe.ok
        ? (probe.latencyMs < 600
            ? const Color(0xFF3E9B63)
            : const Color(0xFFD19A3A))
        : Theme.of(context).colorScheme.error;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        probe.ok ? '${probe.latencyMs} ms' : '不可用',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
