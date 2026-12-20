import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/user_models.dart';
import '../../core/network/domain_manager.dart';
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
  bool _discovering = false;
  int _cacheBytes = 0;

  late final TextEditingController _proxyController;

  @override
  void initState() {
    super.initState();
    _proxyController = TextEditingController(
      text: ref.read(settingsProvider).proxyAddress,
    );
    _refreshCacheSize();
  }

  @override
  void dispose() {
    _proxyController.dispose();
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
        list.isNotEmpty
            ? '已从官方节点发现 ${list.length} 个最新 API 域名'
            : '未能拉取到新域名，继续使用内置与自定义列表',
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
      _snack(
        'API 测速完成：$okCount/${results.length} 可用，已切至 ${dm.activeApiDomain}',
      );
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
      _snack(
        '图床测速完成：$okCount/${results.length} 可用，已切至 ${dm.activeImageDomain}',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _probingImg = false);
      _snack('测速失败：$e');
    }
  }

  Future<void> _addDomainDialog({required bool isApi}) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isApi ? '添加自定义 API 域名' : '添加自定义图床域名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: isApi ? '例如 www.example.com' : '例如 cdn-msp.example.com',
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
      _snack('域名格式无效，请输入有效主机名（例如 www.example.com）');
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final dm = ref.watch(domainManagerProvider);
    final theme = Theme.of(context);

    final apiProbeMap = {for (final p in _apiProbes) p.domain: p};
    final imgProbeMap = {for (final p in _imgProbes) p.domain: p};

    return Scaffold(
      appBar: AppBar(title: const Text('设置与网络线路')),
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
                            '界面主题',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '极简墨黑 / 暖白纸张',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: theme.colorScheme.onSurfaceVariant,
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
                      subtitle: const Text('在列表与详情页对封面应用高斯模糊，适合开发与公共环境浏览'),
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
                            '默认阅读模式',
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
                                  label: Text('条漫滚动'),
                                ),
                                ButtonSegment(
                                  value: ReaderMode.singlePage,
                                  label: Text('单页翻页'),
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
                                  '阅读器后台预加载页数',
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
              const _GroupHeading('API 线路与防失联'),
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
                            label: const Text('并发测速并选最快'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _discovering ? null : _discoverDomains,
                            icon: const Icon(Icons.sync_rounded, size: 17),
                            label: const Text('拉取最新域名'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _addDomainDialog(isApi: true),
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: const Text('自定义域名'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '协议版本：${dm.appVersion}  |  当前节点：${dm.activeApiDomain}',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...dm.allApiDomains.map((domain) {
                        final probe = apiProbeMap[domain];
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
                              if (probe != null) _LatencyBadge(probe: probe),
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
              const _GroupHeading('图床 CDN 线路'),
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
                            label: const Text('图床测速'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _addDomainDialog(isApi: false),
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: const Text('自定义图床'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ...dm.allImageDomains.map((domain) {
                        final probe = imgProbeMap[domain];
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
                              if (probe != null) _LatencyBadge(probe: probe),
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
              const _GroupHeading('代理与网络'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kIsWeb
                            ? '当前处于浏览器本地预览模式，网络请求由本机预览桥接服务直出；在 Android / iOS / 鸿蒙真机上可在此填写独立 HTTP 代理地址。'
                            : '留空则默认跟随系统网络环境，如需指定独立代理可填写 host:port（例如 127.0.0.1:7897）。',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _proxyController,
                              enabled: !kIsWeb,
                              decoration: const InputDecoration(
                                hintText: '127.0.0.1:7897',
                                labelText: 'HTTP 代理地址',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: kIsWeb
                                ? null
                                : () async {
                                    await ref
                                        .read(settingsProvider.notifier)
                                        .setProxyAddress(_proxyController.text);
                                    _snack('代理配置已保存');
                                  },
                            child: const Text('应用'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const _GroupHeading('本地缓存'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.storage_outlined, size: 20),
                  title: const Text('图片与章节缓存'),
                  subtitle: Text(
                    '当前占用：${formatBytes(_cacheBytes)}',
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  trailing: OutlinedButton(
                    onPressed: () async {
                      await ref.read(offlineCacheProvider.notifier).clearAll();
                      await _refreshCacheSize();
                      _snack('已清理全部图片与章节缓存');
                    },
                    child: const Text('清理缓存'),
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
