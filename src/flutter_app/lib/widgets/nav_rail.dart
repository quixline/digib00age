// Persistent left nav rail (design_handoff_tablet_app/README.md §"Nav rail").
// Collapsed 64px / expanded 196px, animates over 180ms. It opens under the header (app_header.dart), whose button
// collapses it. Without the server there is only Local files, drawn as the tablet.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../models/custom_tab.dart';
import '../theme/icons.g.dart';
import '../theme/tokens.dart';
import 'dig_icon.dart';

enum NavKind { home, all, singles, series, unread, reading, read, local, library }

typedef NavTarget = ({NavKind kind, int? tabId});

const homeTarget = (kind: NavKind.home, tabId: null);

class NavRail extends StatelessWidget {
  final bool collapsed;
  final NavTarget active;
  final List<CustomTabInfo> customTabs;
  /// While false (no server, or one that doesn't answer) the rail is only Local files.
  final bool online;
  final void Function(NavTarget target) onSelect;

  const NavRail({
    super.key,
    required this.collapsed,
    required this.active,
    required this.customTabs,
    this.online = true,
    required this.onSelect,
  });

  bool _isActive(NavKind kind, {int? tabId}) =>
      active.kind == kind && active.tabId == tabId;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return AnimatedContainer(
      duration: AppMotion.railDuration,
      curve: AppMotion.railCurve,
      width: collapsed ? 64 : 196,
      decoration: BoxDecoration(
        color: colors.surfaceCard,
        border: Border(right: BorderSide(color: colors.border, width: 1)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (online) ...[
              _Row(
                collapsed: collapsed,
                active: _isActive(NavKind.home),
                svg: DigIcons.home,
                label: 'Home',
                onTap: () => onSelect((kind: NavKind.home, tabId: null)),
              ),
              _Row(
                collapsed: collapsed,
                active: _isActive(NavKind.all),
                svg: DigIcons.grid,
                label: 'All',
                onTap: () => onSelect((kind: NavKind.all, tabId: null)),
              ),
              _Row(
                collapsed: collapsed,
                active: _isActive(NavKind.singles),
                svg: DigIcons.book,
                label: 'Singles',
                onTap: () => onSelect((kind: NavKind.singles, tabId: null)),
              ),
              _Row(
                collapsed: collapsed,
                active: _isActive(NavKind.series),
                svg: DigIcons.layers,
                label: 'Series',
                onTap: () => onSelect((kind: NavKind.series, tabId: null)),
              ),
              _Divider(collapsed: collapsed),
              _Row(
                collapsed: collapsed,
                active: _isActive(NavKind.unread),
                glyph: '○',
                label: 'Unread',
                onTap: () => onSelect((kind: NavKind.unread, tabId: null)),
              ),
              _Row(
                collapsed: collapsed,
                active: _isActive(NavKind.reading),
                glyph: '◐',
                label: 'Reading',
                onTap: () => onSelect((kind: NavKind.reading, tabId: null)),
              ),
              _Row(
                collapsed: collapsed,
                active: _isActive(NavKind.read),
                glyph: '✓',
                label: 'Read',
                onTap: () => onSelect((kind: NavKind.read, tabId: null)),
              ),
              _Divider(collapsed: collapsed),
            ],
            _Row(
              collapsed: collapsed,
              active: _isActive(NavKind.local),
              icon: Icons.tablet_android,
              label: 'Local files',
              onTap: () => onSelect((kind: NavKind.local, tabId: null)),
            ),
            if (online && customTabs.isNotEmpty) ...[
              _Divider(collapsed: collapsed),
              if (!collapsed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                  child: Text('Libraries', style: AppText.of(context).eyebrow()),
                ),
              for (final tab in customTabs)
                _LibraryRow(
                  collapsed: collapsed,
                  active: _isActive(NavKind.library, tabId: tab.id),
                  tab: tab,
                  onTap: () => onSelect((kind: NavKind.library, tabId: tab.id)),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  final bool collapsed;
  const _Divider({required this.collapsed});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 1,
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      color: AppColors.of(context).border,
    );
  }
}

class _Row extends StatelessWidget {
  final bool collapsed;
  final bool active;
  final IconData? icon;
  /// One of the shared drawings (DigIcons).
  final String? svg;
  final String? glyph;
  final String label;
  final VoidCallback onTap;

  const _Row({
    required this.collapsed,
    required this.active,
    this.icon,
    this.svg,
    this.glyph,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final fg = active ? colors.accent : colors.textSecondary;
    final iconWidget = svg != null
        ? DigIcon(svg!, size: 19, color: fg)
        : icon != null
        ? Icon(icon, size: 19, color: fg)
        : SizedBox(
            width: 19,
            child: Text(glyph!, textAlign: TextAlign.center, style: TextStyle(color: fg, fontSize: 15, height: 1)),
          );

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? colors.accentTint : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: collapsed
                ? const EdgeInsets.symmetric(vertical: 10)
                : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: collapsed
                ? Center(child: iconWidget)
                : Row(
                    children: [
                      iconWidget,
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          style: AppText.of(context).label(size: 14, weight: FontWeight.w600, color: fg),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  final bool collapsed;
  final bool active;
  final CustomTabInfo tab;
  final VoidCallback onTap;

  const _LibraryRow({
    required this.collapsed,
    required this.active,
    required this.tab,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? colors.accentTint : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: collapsed
                ? const EdgeInsets.symmetric(vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: collapsed
                // The tab's letter in a thin circle, no disc; the open tab's
                // circle is the accent (v2.18 Item 2, approved mock-up).
                ? Center(
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active ? colors.accentTint : null,
                        border: Border.all(
                          color: active ? colors.accent : colors.borderStrong,
                          width: active ? 2 : 1.5,
                        ),
                      ),
                      child: Text(
                        tab.firstLetterGlyph,
                        // A line exactly the letter's size, spaced evenly, so
                        // the capital sits in the middle, not high.
                        textHeightBehavior: const TextHeightBehavior(
                          leadingDistribution: TextLeadingDistribution.even,
                        ),
                        style: TextStyle(
                          color: active ? colors.accent : colors.textSecondary,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w700,
                          fontSize: 13,
                          height: 1,
                        ),
                      ),
                    ),
                  )
                : Text(
                    tab.name,
                    style: AppText.of(context).label(
                      size: 14,
                      weight: FontWeight.w600,
                      color: active ? colors.accent : colors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
        ),
      ),
    );
  }
}
