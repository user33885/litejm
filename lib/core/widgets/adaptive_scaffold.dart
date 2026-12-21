import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../features/update/update_dialog.dart';
import 'hot_asset_image.dart';

class AdaptiveShellScaffold extends ConsumerStatefulWidget {
  const AdaptiveShellScaffold({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AdaptiveShellScaffold> createState() =>
      _AdaptiveShellScaffoldState();
}

class _AdaptiveShellScaffoldState extends ConsumerState<AdaptiveShellScaffold> {
  static const _destinations = [
    (
      label: '发现',
      icon: Icons.explore_outlined,
      selectedIcon: Icons.explore_rounded,
    ),
    (
      label: '分类',
      icon: Icons.grid_view_outlined,
      selectedIcon: Icons.grid_view_rounded,
    ),
    (
      label: '书架',
      icon: Icons.collections_bookmark_outlined,
      selectedIcon: Icons.collections_bookmark_rounded,
    ),
    (
      label: '我的',
      icon: Icons.person_outline_rounded,
      selectedIcon: Icons.person_rounded,
    ),
  ];

  void _onSelect(int index) {
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      updateProvider.select((s) => s.pendingPopupNonce),
      (prev, next) {
        if (next > (prev ?? 0) && ref.read(updateProvider).hasUpdate) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              UpdateDialogHost.show(context);
            }
          });
        }
      },
    );
    ref.listen<String>(
      updateProvider.select((s) => s.hotConfig.notice.id),
      (prev, next) {
        if (next.isNotEmpty &&
            next != prev &&
            !ref.read(updateProvider).hasUpdate &&
            ref.read(updateProvider.notifier).hasUnreadRemoteNotice()) {
          final notice = ref.read(updateProvider).hotConfig.notice;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              UpdateDialogHost.showNotice(
                context,
                notice: notice,
                onAcknowledge: () => ref
                    .read(updateProvider.notifier)
                    .dismissRemoteNotice(notice.id),
              );
            }
          });
        }
      },
    );

    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final height = size.height;
    final theme = Theme.of(context);
    final isWide = width >= 720;
    final compactHeight = height < 480;
    final brandTitle = ref.watch(
      updateProvider.select((s) {
        final t = s.hotConfig.uiOverrides.brandTitle.trim();
        return t.isNotEmpty ? t : 'LiteJM';
      }),
    );

    if (!isWide) {
      return Scaffold(
        body: widget.navigationShell,
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: theme.colorScheme.outline, width: 1),
            ),
          ),
          child: NavigationBar(
            selectedIndex: widget.navigationShell.currentIndex,
            onDestinationSelected: _onSelect,
            destinations: _destinations
                .map(
                  (d) => NavigationDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: d.label,
                  ),
                )
                .toList(),
          ),
        ),
      );
    }

    return Scaffold(
      body: Row(
        children: [
          Container(
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(color: theme.colorScheme.outline, width: 1),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: IntrinsicHeight(
                      child: NavigationRail(
                        selectedIndex: widget.navigationShell.currentIndex,
                        onDestinationSelected: _onSelect,
                        labelType: NavigationRailLabelType.all,
                        leading: Padding(
                          padding: EdgeInsets.only(
                            top: compactHeight ? 8 : 14,
                            bottom: compactHeight ? 8 : 18,
                          ),
                          child: Column(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: HotAssetImage(
                                  assetKey: 'app_icon',
                                  fallbackAssetPath: 'assets/icon/app_icon.png',
                                  width: compactHeight ? 30 : 36,
                                  height: compactHeight ? 30 : 36,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(
                                    width: compactHeight ? 30 : 36,
                                    height: compactHeight ? 30 : 36,
                                    color: theme.colorScheme.primary,
                                    alignment: Alignment.center,
                                    child: Text(
                                      'JM',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                        fontSize: compactHeight ? 11.5 : 13,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (!compactHeight) ...[
                                const SizedBox(height: 6),
                                Text(
                                  brandTitle,
                                  style: TextStyle(
                                    color: theme.colorScheme.onSurface,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        trailing: Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: EdgeInsets.only(
                                top: 8,
                                bottom: compactHeight ? 8 : 16,
                              ),
                              child: IconButton(
                                onPressed: () => context.push('/settings'),
                                icon: const Icon(Icons.tune_rounded, size: 21),
                                tooltip: '设置',
                              ),
                            ),
                          ),
                        ),
                        destinations: _destinations
                            .map(
                              (d) => NavigationRailDestination(
                                icon: Icon(d.icon),
                                selectedIcon: Icon(d.selectedIcon),
                                label: Text(d.label),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Expanded(child: widget.navigationShell),
        ],
      ),
    );
  }
}
