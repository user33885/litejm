import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class AdaptiveShellScaffold extends StatelessWidget {
  const AdaptiveShellScaffold({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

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
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final height = size.height;
    final theme = Theme.of(context);
    final isWide = width >= 720;
    final compactHeight = height < 480;

    if (!isWide) {
      return Scaffold(
        body: navigationShell,
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: theme.colorScheme.outline, width: 1),
            ),
          ),
          child: NavigationBar(
            selectedIndex: navigationShell.currentIndex,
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
                        selectedIndex: navigationShell.currentIndex,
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
                                child: Image.asset(
                                  'assets/icon/app_icon.png',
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
                                  'LiteJM',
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
          Expanded(child: navigationShell),
        ],
      ),
    );
  }
}
