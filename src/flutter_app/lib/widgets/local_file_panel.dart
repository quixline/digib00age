// A device file's details and what can be done with it, in a panel from the
// right (v2.8 Item 2). It only reports the choice; the page acts on it.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../models/server_details.dart';
import '../services/unreadable_wording.dart';
import '../theme/tokens.dart';
import 'local_file_card.dart';
import 'status_badge.dart';

enum LocalFileAction {
  read,
  /// Opens the comic's issue page (v2.18 Item 6).
  issuePage,
  markRead,
  markUnread,
  moveToFolder,
  deleteDownload,
  remove,
}

/// "48 MB", or "512 KB" under a megabyte.
String bytesWords(int bytes) => bytes >= 1024 * 1024
    ? '${(bytes / (1024 * 1024)).round()} MB'
    : '${(bytes / 1024).ceil()} KB';

/// "48 MB · 26 pages", leaving out what isn't known.
String sizeWords(LocalFile file) {
  final bytes = file.sizeBytes;
  final pages = file.pageCount;
  return [
    if (bytes != null) bytesWords(bytes),
    if (pages != null) '$pages ${pages == 1 ? 'page' : 'pages'}',
  ].join(' · ');
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "28 Nov, 18:40", by the device's own clock.
String asOfWords(DateTime at) {
  final t = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.day} ${_months[t.month - 1]}, ${two(t.hour)}:${two(t.minute)}';
}

/// Shows the panel; null if it is closed without choosing anything. [asOf] is
/// when the server last answered, which what it says is dated by. [canMove] is
/// whether a download can be moved into a folder here.
Future<LocalFileAction?> showLocalFilePanel(
        BuildContext context, LocalFile file,
        {required bool online, DateTime? asOf, bool canMove = false}) =>
    showGeneralDialog<LocalFileAction>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close details',
      barrierColor: Colors.black54,
      transitionDuration: AppMotion.railDuration,
      pageBuilder: (_, _, _) => Align(
        alignment: Alignment.centerRight,
        child: LocalFilePanel(
            file: file, online: online, asOf: asOf, canMove: canMove),
      ),
      transitionBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
            CurvedAnimation(parent: animation, curve: AppMotion.railCurve)),
        child: child,
      ),
    );

class LocalFilePanel extends StatelessWidget {
  const LocalFilePanel(
      {super.key,
      required this.file,
      required this.online,
      this.asOf,
      this.canMove = false});

  final LocalFile file;
  /// Whether the server can be reached.
  final bool online;
  final DateTime? asOf;
  final bool canMove;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    void choose(LocalFileAction action) => Navigator.of(context).pop(action);
    final size = sizeWords(file);
    final isRead = file.readState == 'read';

    return Material(
      color: colors.surfaceCard,
      child: SafeArea(
        child: SizedBox(
          width: 420,
          height: double.infinity,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                          width: 96,
                          height: 144,
                          child: LocalCover(file.coverPath)),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(file.title, style: text.label(size: 20)),
                          const SizedBox(height: 8),
                          if (file.status case final status?)
                            _StatusPill(status),
                          if (file.supported) ...[
                            const SizedBox(height: 8),
                            Text(progressWords(file),
                                style: text.label(size: 13)),
                            const SizedBox(height: 4),
                            LinearProgressIndicator(
                              value: isRead ? 1 : file.progressPercent / 100,
                              backgroundColor: colors.surfaceSunken,
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close, color: colors.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _Fact('File name', file.fileName),
                _Fact('Location', file.fullLocation),
                if (size.isNotEmpty) _Fact('Size', size),
                if (file.server case final server?) ...[
                  const SizedBox(height: 8),
                  _FromServer(server, online: online, asOf: asOf),
                ],
                const SizedBox(height: 20),
                if (file.supported)
                  FilledButton(
                    onPressed: () => choose(LocalFileAction.read),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.accent,
                      foregroundColor: colors.onAccent,
                      minimumSize: const Size.fromHeight(44),
                      shape: _shape,
                    ),
                    child: Text(switch (file.readState) {
                      'read' => 'Read again',
                      'reading' => 'Continue reading',
                      _ => 'Start reading',
                    }),
                  )
                else
                  _UnreadableNotice(file),
                // Under the read button, for every comic that can be read.
                if (file.supported)
                  _Button('Issue page', () => choose(LocalFileAction.issuePage),
                      trailing: Icons.chevron_right),
                if (file.canBeMarked)
                  _Button(
                    isRead ? 'Mark as unread' : 'Mark as read',
                    () => choose(isRead
                        ? LocalFileAction.markUnread
                        : LocalFileAction.markRead),
                  ),
                if (file.isDownload)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (canMove) ...[
                        Expanded(
                          child: _Button(
                            'Move to a folder',
                            () => choose(LocalFileAction.moveToFolder),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: _Button(
                          'Delete download',
                          () => choose(LocalFileAction.deleteDownload),
                          colour: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  )
                else if (file.folder == null)
                  _Button(
                    'Remove from list (the file is kept)',
                    () => choose(LocalFileAction.remove),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'This file is in a folder you added. To take it off the '
                      'list, remove that folder in Manage folders.',
                      style: text.secondary(size: 12),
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

// Amber can't be read on the light theme's pale surfaces.
Color _amber(BuildContext context) =>
    Theme.of(context).brightness == Brightness.light
        ? const Color(0xFF8A5300)
        : Colors.amber;

// What the server last said of the issue this file is. It can only be looked
// at here.
class _FromServer extends StatelessWidget {
  const _FromServer(this.server, {required this.online, this.asOf});

  final ServerDetails server;
  final bool online;
  final DateTime? asOf;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final rating = server.rating;
    final published = [?server.publisher, ?server.year].join(' · ');
    final dated = [
      if (asOf case final at?) 'As of ${asOfWords(at)}.',
      if (!online) 'View only while offline.',
    ].join(' ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('FROM YOUR SERVER', style: text.eyebrow()),
          const SizedBox(height: 8),
          _Fact('Favourite', server.favorite ? '★ Yes' : 'No',
              wide: true, colour: server.favorite ? _amber(context) : null),
          _Fact(
            'Your rating',
            rating == null
                ? 'Not rated'
                : '★' * rating.clamp(0, 5) + '☆' * (5 - rating.clamp(0, 5)),
            wide: true,
            colour: rating == null ? null : _amber(context),
          ),
          _Fact('Reading queue', server.queued ? 'Queued' : 'Not queued',
              wide: true),
          if (published.isNotEmpty)
            _Fact('Publisher · year', published, wide: true),
          if (dated.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(dated,
                  style: text.secondary(
                      size: 11,
                      color:
                          online ? colors.textSecondary : _amber(context))),
            ),
        ],
      ),
    );
  }
}

// Why this file can't be read, or that the app is still finding out.
class _UnreadableNotice extends StatelessWidget {
  const _UnreadableNotice(this.file);

  final LocalFile file;

  @override
  Widget build(BuildContext context) {
    final text = AppText.of(context);
    final amber = _amber(context);
    final reason = file.unreadable;
    final wording = reason == null ? null : wordingFor(reason);
    final body = AppColors.of(context).textPrimary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: amber),
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(wording?.short ?? 'Checking…',
              style: text.label(size: 13, color: amber)),
          const SizedBox(height: 6),
          Text(wording?.sentence ?? 'The app is still reading this file.',
              style: text.secondary(size: 13, color: body)),
          if (wording?.hint case final hint?) ...[
            const SizedBox(height: 6),
            Text(hint, style: text.secondary(size: 13, color: body)),
          ],
        ],
      ),
    );
  }
}

final _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppSpacing.radiusMd));

class _Button extends StatelessWidget {
  const _Button(this.label, this.onPressed, {this.colour, this.trailing});

  final String label;
  final VoidCallback onPressed;
  final Color? colour;
  final IconData? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: colour ?? colors.textPrimary,
          side: BorderSide(color: colors.borderStrong),
          minimumSize: const Size.fromHeight(44),
          shape: _shape,
        ),
        child: trailing == null
            ? Text(label)
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(label),
                  const SizedBox(width: 6),
                  Icon(trailing, size: 18),
                ],
              ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.status);

  final LocalStatus status;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(5, 4, 12, 4),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.of(context).borderStrong),
          borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: StatusBadge(status)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(status.label,
                  style: AppText.of(context).label(size: 12)),
            ),
          ],
        ),
      );
}

class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value, {this.wide = false, this.colour});

  final String name;
  final String value;
  /// Whether the name needs the wider room of the server's facts.
  final bool wide;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: wide ? 130 : 90,
            child: Text(name,
                style: text.secondary(size: 13, color: colors.textSecondary)),
          ),
          Expanded(
              child: Text(value,
                  style: text.secondary(
                      size: 13, color: colour ?? colors.textPrimary))),
        ],
      ),
    );
  }
}
