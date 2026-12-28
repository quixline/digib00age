// First-launch interstitial (route '/welcome') — also reachable any time
// afterwards via Settings > "What is this app?". Explains what digib00age is
// and routes into the two existing entry flows (server settings, local file
// picker) rather than introducing new ones. It may be the first thing a new
// reader sees, so it also says what the server and its tools are and links to
// the website where they can be had. When the app has its welcome guide (the
// bundled comic) a card opens it.
//
// Laid out to use the whole tablet: portrait spreads one column over the full
// height; landscape puts the pitch and buttons on the left and the feature
// cards, guide card and server panel on the right. If the sections don't fit
// the height they are all scaled down together rather than cut off or scrolled.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/settings_service.dart';
import '../theme/tokens.dart';

class WelcomeScreen extends StatefulWidget {
  final SettingsService settings;

  /// The website where the companion server can be had.
  static final Uri siteUri = Uri.parse('https://digib00age.cc');

  /// Opens a link outside the app. Replaced in tests.
  @visibleForTesting
  static Future<bool> Function(Uri uri) openLink = (uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  /// Opens the bundled welcome guide; false if it couldn't be made ready. Null
  /// hides the guide card.
  final Future<bool> Function()? onOpenGuide;

  /// The cover shown on the guide card.
  static const guideCover = 'assets/guide/cover.webp';

  const WelcomeScreen({super.key, required this.settings, this.onOpenGuide});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  late bool _dontShowAgain;

  @override
  void initState() {
    super.initState();
    _dontShowAgain = widget.settings.suppressWelcome;
  }

  void _finish() {
    if (!mounted) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushReplacementNamed('/');
    }
  }

  // Saved at once, so that it holds however the screen is left.
  void _setDontShow(bool value) {
    widget.settings.suppressWelcome = value;
    setState(() => _dontShowAgain = value);
  }

  Future<void> _goConnect() async {
    await Navigator.of(context).pushNamed('/settings');
    if (!mounted) return;
    _finish();
  }

  // The app afresh, on the Local files page.
  void _goLocal() => Navigator.of(
    context,
  ).pushNamedAndRemoveUntil('/', (_) => false, arguments: 'local');

  Future<void> _openGuide() async {
    final ok = await widget.onOpenGuide!();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("The welcome guide couldn't be opened")),
      );
    }
  }

  Future<void> _openSite() async {
    final ok = await WelcomeScreen.openLink(WelcomeScreen.siteUri);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${WelcomeScreen.siteUri.host}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final style = _WelcomeStyle(context, colors);
    final canClose = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Column(
          children: [
            _Header(
              colors: colors,
              logo: style.logo,
              onClose: canClose ? () => Navigator.of(context).pop() : null,
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide =
                      box.maxWidth >= 1200 && box.maxWidth > box.maxHeight;
                  final margin = wide ? 44.0 : 40.0;
                  final top = wide ? 28.0 : 36.0;
                  final bottom = wide ? 24.0 : 28.0;
                  final cap = wide ? 1600.0 : 880.0;
                  final width =
                      (box.maxWidth > cap ? cap : box.maxWidth) - 2 * margin;
                  // The layout is made at its natural size, stretched to the
                  // height if there is room to spare, and scaled down as one
                  // piece if there isn't, so nothing is cut off or scrolled.
                  return Padding(
                    padding: EdgeInsets.fromLTRB(margin, top, margin, bottom),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: width,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: box.maxHeight - top - bottom,
                          ),
                          child: wide
                              ? _landscape(style, width)
                              : _portrait(style, width),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _portrait(_WelcomeStyle s, double width) {
    const gap = SizedBox(height: 24);
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Pitch(
          style: s,
          headlineSize: 76,
          introInset: (width - 640).clamp(0.0, 400.0).toDouble(),
        ),
        gap,
        _Actions(
          style: s,
          onConnect: _goConnect,
          onLocal: _goLocal,
          sideBySide: true,
        ),
        if (widget.onOpenGuide != null) ...[
          const SizedBox(height: 16),
          _GuideCard(style: s, onOpen: _openGuide),
        ],
        gap,
        _FeatureGrid(style: s, compactText: false),
        gap,
        _ServerPanel(
          style: s,
          onOpenSite: _openSite,
          compactText: false,
          // Its text and button need about 620 across to sit side by side.
          stacked: width < 620,
        ),
        gap,
        _Footer(
          style: s,
          value: _dontShowAgain,
          onChanged: _setDontShow,
          stacked: false,
        ),
      ],
    );
  }

  Widget _landscape(_WelcomeStyle s, double width) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 540,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Pitch(style: s, headlineSize: 60),
                const SizedBox(height: 24),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Actions(
                      style: s,
                      onConnect: _goConnect,
                      onLocal: _goLocal,
                      sideBySide: false,
                    ),
                    const SizedBox(height: 28),
                    _Footer(
                      style: s,
                      value: _dontShowAgain,
                      onChanged: _setDontShow,
                      stacked: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 48),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _FeatureGrid(style: s, compactText: true),
                const SizedBox(height: 20),
                if (widget.onOpenGuide != null) ...[
                  _GuideCard(style: s, onOpen: _openGuide),
                  const SizedBox(height: 20),
                ],
                _ServerPanel(
                  style: s,
                  onOpenSite: _openSite,
                  compactText: true,
                  // The right-hand column is what is left of the width.
                  stacked: width - 540 - 48 < 620,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Colours and type shared by the pieces of this screen.
class _WelcomeStyle {
  final AppColors colors;
  final AppText text;
  final bool light;

  _WelcomeStyle(BuildContext context, this.colors)
    : text = AppText.of(context),
      light = Theme.of(context).brightness == Brightness.light;

  String get logo =>
      light ? 'assets/logo/lockup-dark.png' : 'assets/logo/lockup-light.png';

  // The accent as small text: the brand blue itself is too dim on the dark
  // canvas and too pale on the light one, so each theme gets its own shade.
  Color get accentText =>
      light ? const Color(0xFF0039AB) : const Color(0xFF6FA0FF);
  Color get green => light ? const Color(0xFF1F7A48) : const Color(0xFF4FC98A);
  Color get outline => light ? const Color(0xFF8E9AA8) : colors.borderStrong;

  TextStyle bodyText(double size) =>
      text.secondary(size: size).copyWith(height: 1.5);
}

class _Header extends StatelessWidget {
  final AppColors colors;
  final String logo;
  final VoidCallback? onClose;
  const _Header({
    required this.colors,
    required this.logo,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 84,
      padding: const EdgeInsets.symmetric(horizontal: 40),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Image.asset(logo, height: 36),
          if (onClose != null)
            IconButton(
              iconSize: 30,
              tooltip: 'Close',
              icon: Icon(Icons.close, color: colors.textSecondary),
              onPressed: onClose,
            ),
        ],
      ),
    );
  }
}

class _Pitch extends StatelessWidget {
  final _WelcomeStyle style;
  final double headlineSize;

  /// Space kept clear to the right of the intro paragraph, to stop its lines
  /// running too long. Padding rather than a width limit, because the screen
  /// measures its own height ahead of layout and a limit would be ignored.
  final double introInset;
  const _Pitch({
    required this.style,
    required this.headlineSize,
    this.introInset = 0,
  });

  @override
  Widget build(BuildContext context) {
    final c = style.colors;
    final body = style.bodyText(20).copyWith(height: 1.55);
    final strong = body.copyWith(
      fontWeight: FontWeight.w700,
      color: c.textPrimary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'PROCESS, ORGANISE & READ ANYWHERE',
          style: style.text
              .label(size: 15, color: style.accentText)
              .copyWith(letterSpacing: 2.2),
        ),
        const SizedBox(height: 18),
        Text(
          'Your comic library,\nyour way.',
          style: TextStyle(
            fontFamily: 'BigShouldersDisplay',
            fontWeight: FontWeight.w800,
            fontSize: headlineSize,
            height: 1,
            letterSpacing: 0,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 18),
        Padding(
          padding: EdgeInsets.only(right: introInset),
          child: Text.rich(
            TextSpan(
              style: body,
              children: [
                const TextSpan(text: 'Open '),
                TextSpan(text: 'CBZ and CBR', style: strong),
                const TextSpan(
                  text:
                      ' comics stored on this tablet right now, with no setup. '
                      'Or connect to your own self-hosted ',
                ),
                TextSpan(text: 'digib00age', style: strong),
                const TextSpan(
                  text:
                      ' server for synced reading, custom libraries and full '
                      'metadata editing.',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Actions extends StatelessWidget {
  final _WelcomeStyle style;
  final VoidCallback onConnect;
  final VoidCallback onLocal;
  final bool sideBySide;
  const _Actions({
    required this.style,
    required this.onConnect,
    required this.onLocal,
    required this.sideBySide,
  });

  @override
  Widget build(BuildContext context) {
    final c = style.colors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final labelStyle = style.text.label(size: 20);
    final connect = FilledButton.icon(
      onPressed: onConnect,
      icon: const Icon(Icons.cloud_outlined, size: 26),
      label: const Text('Connect to a server'),
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        minimumSize: const Size.fromHeight(68),
        textStyle: labelStyle,
        shape: shape,
      ),
    );
    final local = OutlinedButton.icon(
      onPressed: onLocal,
      icon: const Icon(Icons.folder_open, size: 26),
      label: const Text('Browse local files'),
      style: OutlinedButton.styleFrom(
        foregroundColor: c.textPrimary,
        side: BorderSide(color: style.outline, width: 1.5),
        minimumSize: const Size.fromHeight(68),
        textStyle: labelStyle,
        shape: shape,
      ),
    );
    if (sideBySide) {
      return Row(
        children: [
          Expanded(child: connect),
          const SizedBox(width: 16),
          Expanded(child: local),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [connect, const SizedBox(height: 14), local],
    );
  }
}

/// The way into the bundled comic: its cover, a line about it and a button.
class _GuideCard extends StatelessWidget {
  final _WelcomeStyle style;
  final VoidCallback onOpen;
  const _GuideCard({required this.style, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final c = style.colors;
    const coverWidth = 84.0;
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: coverWidth,
        height: coverWidth * 1264 / 848,
        decoration: BoxDecoration(
          border: Border.all(color: c.borderStrong),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Image.asset(
          WelcomeScreen.guideCover,
          fit: BoxFit.cover,
          semanticLabel: 'Cover of the welcome guide',
        ),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'NEW HERE?',
          style: style.text
              .label(size: 13, color: style.accentText)
              .copyWith(letterSpacing: 2.2),
        ),
        const SizedBox(height: 4),
        Text('Welcome to digib00age', style: style.text.label(size: 24)),
        const SizedBox(height: 4),
        Text(
          'A five-page comic that shows you around. It reads on this tablet with no server.',
          style: style.bodyText(17),
        ),
      ],
    );
    final button = FilledButton(
      onPressed: onOpen,
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        minimumSize: const Size(0, 56),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        textStyle: style.text.label(size: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: const Text('Read it'),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      decoration: BoxDecoration(
        color: c.cardFill,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          cover,
          const SizedBox(width: 24),
          Expanded(child: text),
          const SizedBox(width: 24),
          button,
        ],
      ),
    );
  }
}

class _FeatureGrid extends StatelessWidget {
  final _WelcomeStyle style;
  final bool compactText;
  const _FeatureGrid({required this.style, required this.compactText});

  static const _cards = [
    (
      'Tablet Reader',
      'IN THIS APP',
      true,
      'Scroll or page reading modes, light and dark themes, offline downloads, '
          'and local folder browsing for CBZ and CBR.',
    ),
    (
      'Synced Library',
      'SERVER',
      false,
      'Pick up where you left off across web and Android, with a visible sync '
          'indicator, custom libraries, ratings and a reading queue.',
    ),
    (
      'Metadata Control',
      'SERVER',
      false,
      'Built around ComicInfo.xml. Basic and Full editors, plus ComicVine '
          'lookup through ComicTagger.',
    ),
    (
      'Processing Tools',
      'SERVER',
      false,
      'Convert CBR and PDF to CBZ, optimise pages to WebP, batch-rename, and '
          'auto-run staging folder pipelines.',
    ),
  ];

  Widget _card(int i) {
    final (title, tag, inApp, body) = _cards[i];
    return _FeatureCard(
      style: style,
      title: title,
      tag: tag,
      inApp: inApp,
      body: body,
      textSize: compactText ? 16 : 17,
    );
  }

  Widget _row(int a, int b) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _card(a)),
        const SizedBox(width: 16),
        Expanded(child: _card(b)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'WHAT DIGIB00AGE DOES',
          style: style.text
              .label(size: 14, color: style.colors.textSecondary)
              .copyWith(letterSpacing: 2),
        ),
        const SizedBox(height: 14),
        _row(0, 1),
        const SizedBox(height: 16),
        _row(2, 3),
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  final _WelcomeStyle style;
  final String title;
  final String tag;
  final bool inApp;
  final String body;
  final double textSize;
  const _FeatureCard({
    required this.style,
    required this.title,
    required this.tag,
    required this.inApp,
    required this.body,
    required this.textSize,
  });

  @override
  Widget build(BuildContext context) {
    final c = style.colors;
    final tagColour = inApp ? style.green : style.accentText;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: c.cardFill,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: style.text.label(size: 22))),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: tagColour, width: 1.5),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  tag,
                  style: style.text
                      .label(size: 12, color: tagColour)
                      .copyWith(letterSpacing: 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(body, style: style.bodyText(textSize)),
        ],
      ),
    );
  }
}

class _ServerPanel extends StatelessWidget {
  final _WelcomeStyle style;
  final VoidCallback onOpenSite;
  final bool compactText;
  final bool stacked;
  const _ServerPanel({
    required this.style,
    required this.onOpenSite,
    required this.compactText,
    required this.stacked,
  });

  @override
  Widget build(BuildContext context) {
    final c = style.colors;
    final size = compactText ? 16.0 : 17.0;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'New to digib00age? Get the free companion server',
          style: style.text.label(size: 22),
        ),
        const SizedBox(height: 10),
        Text(
          'Runs on your own hardware: Windows, Linux or Docker. 100% free, GPLv3 '
          'open source, no account or cloud. Built and tested for single-user '
          'personal collections.',
          style: style.bodyText(size),
        ),
      ],
    );
    final button = OutlinedButton.icon(
      onPressed: onOpenSite,
      iconAlignment: IconAlignment.end,
      icon: const Icon(Icons.open_in_new, size: 22),
      label: Text(WelcomeScreen.siteUri.host),
      style: OutlinedButton.styleFrom(
        foregroundColor: style.accentText,
        side: BorderSide(color: style.accentText, width: 1.5),
        minimumSize: const Size(0, 60),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        textStyle: style.text.label(size: 19),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );

    final content = stacked
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [text, const SizedBox(height: 18), button],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: text),
              const SizedBox(width: 28),
              button,
            ],
          );

    // The accent bar down the left edge is its own strip, clipped to the
    // rounded corners: a border with one coloured side cannot be rounded.
    return Container(
      decoration: BoxDecoration(
        color: c.cardFill,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 5, color: c.accent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(23, 26, 28, 26),
                  child: content,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final _WelcomeStyle style;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool stacked;
  const _Footer({
    required this.style,
    required this.value,
    required this.onChanged,
    required this.stacked,
  });

  @override
  Widget build(BuildContext context) {
    final c = style.colors;
    final box = InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 40,
              height: 40,
              child: Transform.scale(
                scale: 1.3,
                child: Checkbox(
                  value: value,
                  onChanged: (v) => onChanged(v ?? false),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              "Don't show this again",
              style: style.text.secondary(size: 18),
            ),
          ],
        ),
      ),
    );
    final hint = Text(
      'Reopen any time from Settings → What is this app?',
      textAlign: stacked ? TextAlign.start : TextAlign.end,
      style: style.text.secondary(size: 16, color: c.textSecondary),
    );
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [box, const SizedBox(height: 6), hint],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        box,
        const SizedBox(width: 16),
        Flexible(child: hint),
      ],
    );
  }
}
