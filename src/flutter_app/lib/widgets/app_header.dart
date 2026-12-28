// The header, as the web's: it runs the full width of the screen and stays put, with the nav rail opening under it.
// The sidebar button sits over the rail's own column; then the logo (which goes Home), the search and Settings.
// (v2.13 Item 6; before this, each screen drew its own copy of the bar beside the rail.)
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../theme/icons.g.dart';
import '../theme/tokens.dart';
import 'dig_icon.dart';

/// How a screen lets the header's search reach what only the screen knows: Local files searches the files it has
/// listed. Set by that screen while it is showing; null otherwise.
class SearchHook {
  Future<void> Function()? open;
}

class AppHeader extends StatelessWidget {
  /// The rail is narrow, so the logo moves up to meet it.
  final bool collapsed;

  /// Whether the logo can go Home (the server answers).
  final bool homeEnabled;

  /// What the search field says: it searches the page you are on ("Search All", "Search Local files").
  final String searchLabel;
  final VoidCallback onToggle;
  final VoidCallback onHome;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  const AppHeader({
    super.key,
    required this.collapsed,
    required this.homeEnabled,
    required this.searchLabel,
    required this.onToggle,
    required this.onHome,
    required this.onSearch,
    required this.onSettings,
  });

  /// The collapsed rail's width, which the toggle is as wide as, and the open rail's extra, which the spacer is.
  static const toggleWidth = 64.0;
  static const spacerWidth = 196.0 - toggleWidth;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      height: 56,
      decoration: BoxDecoration(
        color: colors.surfaceCard,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: toggleWidth,
            child: Center(
              child: _HeaderButton(
                tooltip: collapsed ? 'Expand the side menu' : 'Collapse the side menu',
                onTap: onToggle,
                icon: DigIcon(DigIcons.sidebar, size: 20, color: colors.textMuted),
              ),
            ),
          ),
          AnimatedContainer(
            duration: AppMotion.railDuration,
            curve: AppMotion.railCurve,
            width: collapsed ? 0 : spacerWidth,
          ),
          Tooltip(
            message: 'Home',
            child: InkWell(
              onTap: homeEnabled ? onHome : null,
              child: Padding(
                padding: const EdgeInsets.only(left: 24, right: 8),
                child: Image.asset(
                  Theme.of(context).brightness == Brightness.light
                      ? 'assets/logo/lockup-dark.png'
                      : 'assets/logo/lockup-light.png',
                  height: 24,
                ),
              ),
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: _SearchPill(label: searchLabel, onTap: onSearch),
              ),
            ),
          ),
          const SizedBox(width: 12),
          _HeaderButton(
            tooltip: 'Settings',
            onTap: onSettings,
            icon: DigIcon(DigIcons.gear, size: 20, color: colors.textMuted),
          ),
          const SizedBox(width: 14),
        ],
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  final String tooltip;
  final VoidCallback onTap;
  final Widget icon;
  const _HeaderButton({required this.tooltip, required this.onTap, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: 38,
        height: 38,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: Center(child: icon)),
        ),
      ),
    );
  }
}

class _SearchPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _SearchPill({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Tooltip(
      message: 'Search',
      child: Material(
        color: colors.surfaceRaised,
        shape: StadiumBorder(side: BorderSide(color: colors.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  DigIcon(DigIcons.search, size: 16, color: colors.textSecondary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.of(context).label(size: 13, weight: FontWeight.w400, color: colors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
