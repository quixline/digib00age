// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/api_service.dart';
import '../services/download_service.dart';
import '../services/sync_service.dart';
import '../services/unreadable_wording.dart';
import '../theme/tokens.dart';
import '../widgets/card_face.dart';
import '../widgets/status_button.dart';
import '../widgets/blurred_backdrop.dart';
import '../widgets/field_link.dart';
import '../widgets/pill_button.dart';
import '../services/error_log.dart';
import '../services/server_images.dart';

/// The `/series` route's arguments where the series is narrowed to one field's
/// value, or to a search's words; otherwise the anchor's id alone will do.
class SeriesRoute {
  const SeriesRoute(this.anchorId, {this.field, this.value, this.q});

  final int anchorId;
  final String? field;
  final String? value;
  final String? q;
}

class SeriesDetailScreen extends StatefulWidget {
  final int anchorId;
  // With these, only the issues that match are listed.
  final String? field;
  final String? value;
  final String? q;
  final ApiService api;
  final DownloadService downloads;
  final SyncService sync;

  const SeriesDetailScreen({
    super.key,
    required this.anchorId,
    required this.api,
    required this.downloads,
    required this.sync,
    this.field,
    this.value,
    this.q,
  });

  @override
  State<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends State<SeriesDetailScreen> {
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await widget.api.getSeriesDetail(
        widget.anchorId,
        field: widget.field,
        value: widget.value,
        q: widget.q,
      );
      if (mounted) {
        setState(() {
          _data = data;
          _loading = false;
        });
      }
    } catch (e) {
      ErrorLog.warn('server', "Couldn't load a series", e);
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  // A failed mark leaves the screen as it is: reloading with the server out of
  // reach would swap the list for an error.
  Future<void> _markAllRead() async {
    final issues = (_data?['issues'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    for (final iss in issues) {
      if (!await widget.sync.mark(iss['id'] as int, read: true)) return;
    }
    _load();
  }

  Future<void> _toggleStatus(int issueId, String currentStatus) async {
    if (await widget.sync.mark(issueId, read: currentStatus != 'read')) _load();
  }

  // Rebuild on return: the issue page can add or remove a download.
  Future<void> _openIssue(int issueId) async {
    await Navigator.of(context).pushNamed('/issue', arguments: issueId);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
      );
    }

    final d = _data!;
    final seriesName = d['series'] as String;
    final publisher = d['publisher'] as String?;
    final year = d['year'] as int?;
    final genres = List<String>.from(d['genres'] as List? ?? []);
    final coverPath = d['cover_path'] as String?;
    final issues = (d['issues'] as List).cast<Map<String, dynamic>>();
    final orientation = MediaQuery.orientationOf(context);
    final backdropHeight = orientation == Orientation.portrait ? 420.0 : 360.0;

    return Stack(
      children: [
        if (coverPath != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: backdropHeight,
            child: BlurredBackdrop(imageUrl: '${widget.api.baseUrl}$coverPath'),
          ),
        CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        PillButton(
                          label: '← Back',
                          onTap: () => Navigator.of(context).pop(),
                        ),
                        PillButton(label: 'Mark all read', onTap: _markAllRead),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(seriesName, style: AppText.of(context).titleMedium()),
                    const SizedBox(height: 8),
                    Text(
                      [?publisher, ?year?.toString()].join(' · '),
                      style: AppText.of(context).secondary(),
                    ),
                    const SizedBox(height: 12),
                    if (genres.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final g in genres)
                            GenreTag(
                              g,
                              onTap: () => openField(context, 'genre', g),
                            ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    Text(
                      '${issues.length} issue${issues.length == 1 ? '' : 's'}',
                      style: AppText.of(context).meta(),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
              sliver: SliverList.separated(
                itemCount: issues.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final iss = issues[i];
                  return _IssueRow(
                    issue: iss,
                    api: widget.api,
                    downloads: widget.downloads,
                    seriesName: seriesName,
                    onToggleStatus: _toggleStatus,
                    onOpen: () => _openIssue(iss['id'] as int),
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _IssueRow extends StatefulWidget {
  final Map<String, dynamic> issue;
  final ApiService api;
  final DownloadService downloads;
  final String seriesName;
  final Future<void> Function(int issueId, String currentStatus) onToggleStatus;
  final VoidCallback onOpen;

  const _IssueRow({
    required this.issue,
    required this.api,
    required this.downloads,
    required this.seriesName,
    required this.onToggleStatus,
    required this.onOpen,
  });

  @override
  State<_IssueRow> createState() => _IssueRowState();
}

class _IssueRowState extends State<_IssueRow> {
  bool _downloading = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final issue = widget.issue;
    final number = issue['number'] as String?;
    final title = issue['title'] as String?;
    final year = issue['year'] as int?;
    final pageCount = issue['page_count'] as int?;
    final summary = issue['summary'] as String?;
    final readStatus = issue['read_status'] as String? ?? 'unread';
    final missing = issue['missing'] as bool? ?? false;
    final coverPath = issue['cover_path'] as String? ?? '';

    final favourite = issue['favorites'] as bool? ?? false;
    final flagged = issue['flagged_for_review'] as bool? ?? false;
    final bgColor = readStatus == 'reading'
        ? Color.alphaBlend(
            AppMarks.progress.withValues(alpha: 0.08),
            colors.surfaceCard,
          )
        : colors.surfaceCard;

    // As the desktop reader's and the web's series lists: the cover fills the
    // row's height, flush beside the bar that says how the issue stands.
    return RowFace(
      key: const Key('issue-row'),
      colour: bgColor,
      radius: AppSpacing.radiusMd,
      onTap: missing ? null : widget.onOpen,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RowStripe(
              readStatus,
              percent: pagesPercent(
                issue['current_page'] as int? ?? 0,
                pageCount,
              ),
            ),
            SizedBox(
              key: const Key('list-cover'),
              width: RowFace.coverWidth,
              height: RowFace.coverHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CachedNetworkImage(
                    imageUrl: '${widget.api.baseUrl}$coverPath',
                    cacheManager: serverCoverCache,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    errorWidget: (_, _, _) => Container(
                      color: colors.surfaceRaised,
                      child: Icon(
                        Icons.menu_book_outlined,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  ...coverMarks(favourite: favourite, flagged: flagged),
                ],
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 34,
              child: Center(
                child: Text(
                  number != null ? '#$number' : '',
                  textAlign: TextAlign.center,
                  style: text.label(
                    size: 13,
                    weight: FontWeight.w700,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title ?? widget.seriesName,
                      style: text.label(
                        size: 14,
                        color: missing ? colors.textMuted : colors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (year != null) '$year',
                        if (pageCount != null) '$pageCount pages',
                      ].join(' · '),
                      style: text.meta(),
                    ),
                    if (summary != null && summary.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        summary,
                        style: text.meta(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (!missing) Center(child: _buildDownloadButton()),
            const SizedBox(width: 8),
            Center(
              child: StatusButton(
                status: readStatus,
                onTap: () =>
                    widget.onToggleStatus(issue['id'] as int, readStatus),
              ),
            ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }

  Widget _buildDownloadButton() {
    if (_downloading) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final id = widget.issue['id'] as int;
    final downloaded = widget.downloads.findByIssueId(id) != null;
    return IconButton(
      icon: Icon(
        downloaded ? Icons.download_done : Icons.download_for_offline_outlined,
        color: downloaded
            ? Colors.greenAccent
            : AppColors.of(context).textMuted,
        size: 20,
      ),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      onPressed: () => downloaded ? _confirmDelete(id) : _download(id),
    );
  }

  Future<void> _download(int id) async {
    setState(() => _downloading = true);
    try {
      await widget.downloads.download(
        id,
        series: widget.seriesName,
        number: widget.issue['number'] as String?,
        title: widget.issue['title'] as String?,
      );
    } catch (e) {
      ErrorLog.warn('download', "Couldn't download an issue", e);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(downloadFailure(e))));
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _confirmDelete(int id) async {
    // Pop with the dialog's own context: the dialog sits on the root
    // navigator, this row on ShellScreen's nested one.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete download?'),
        content: const Text('This deletes the offline copy from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.downloads.delete(id);
      if (mounted) setState(() {});
    }
  }
}
