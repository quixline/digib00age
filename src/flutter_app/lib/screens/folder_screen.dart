// Folder View browse mode (CUSTOM_TABS_SPEC.md §9) for folder-mode custom tabs
// (e.g. "2000 AD"). Mirrors BrowseScreen's grid/card conventions exactly —
// folder tiles and issue-file tiles both render through the shared CoverCard
// widget so they're visually identical to every other library card.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../models/folder_entry.dart';
import '../models/issue.dart';
import '../services/api_service.dart';
import '../theme/tokens.dart';

import '../widgets/az_rail.dart';
import '../widgets/card_face.dart';
import '../widgets/cover_card.dart';
import '../widgets/page_backdrop.dart';

class FolderFilter {
  final int tabId;
  final String tabName;
  final String path; // "" = root of this tab's folder tree

  const FolderFilter({required this.tabId, required this.tabName, this.path = ''});

  String get currentName => path.isEmpty ? tabName : path.split('/').last;
}

class FolderScreen extends StatefulWidget {
  final ApiService api;
  final FolderFilter filter;

  const FolderScreen({
    super.key,
    required this.api,
    required this.filter,
  });

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  List<FolderEntry> _folders = [];
  List<Issue> _files = [];
  bool _loading = true;
  String? _error;
  // The A-Z side bar: each item's letter (folders, then comics, as listed), the
  // letter last jumped to, and the card it went to.
  List<String> _letters = [];
  String? _picked;
  final _scroll = ScrollController();
  final _target = GlobalKey();
  SliverGridDelegateWithFixedCrossAxisCount? _grid;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final contents = await widget.api.getFolderContents(widget.filter.tabId, widget.filter.path);
      if (!mounted) return;
      setState(() {
        _folders = contents.folders;
        _files = contents.files;
        _letters = [
          for (final folder in contents.folders) azLetter(folder.name),
          for (final file in contents.files) azLetter(file.series),
        ];
        _picked = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  void _openSubfolder(String name) {
    final newPath = widget.filter.path.isEmpty ? name : '${widget.filter.path}/$name';
    Navigator.of(context).pushNamed(
      '/folder',
      arguments: FolderFilter(tabId: widget.filter.tabId, tabName: widget.filter.tabName, path: newPath),
    );
  }

  // There are no pages here, so a letter only scrolls.
  void _jumpTo(String letter) {
    final index = _letters.indexOf(letter);
    final grid = _grid;
    if (index < 0 || grid == null) return;
    setState(() => _picked = letter);
    azReveal(
      _scroll,
      _target,
      (index ~/ grid.crossAxisCount) *
          (grid.mainAxisExtent! + grid.mainAxisSpacing),
    );
  }

  bool get _hasRail => !_loading && _error == null && azUseful(_letters);

  CoverCardData _folderCard(FolderEntry entry, {bool ringed = false}) {
    return CoverCardData(
      title: entry.name,
      year: entry.yearLabel,
      count: issuesWords(entry.issueCount),
      coverUrl: entry.coverPath == null ? null : '${widget.api.baseUrl}${entry.coverPath}',
      state: 'unread',
      ringed: ringed,
      onTap: () => _openSubfolder(entry.name),
    );
  }

  CoverCardData _fileCard(Issue issue, {bool ringed = false}) {
    final isProgress = issue.readStatus == 'reading';
    final progressPercent = isProgress && issue.pageCount != null && issue.pageCount! > 0
        ? ((issue.currentPage / issue.pageCount!) * 100).round()
        : 0;
    return CoverCardData(
      title: issue.number != null && issue.number!.isNotEmpty
          ? '${issue.series} #${issue.number}'
          : (issue.title ?? issue.series),
      year: issue.year?.toString(),
      count: pagesWords(issue.pageCount),
      genres: issue.genres,
      rating: issue.personalRating,
      coverUrl: '${widget.api.baseUrl}${issue.coverPath}',
      state: issue.readStatus == 'read' ? 'read' : (isProgress ? 'progress' : 'unread'),
      progressPercent: progressPercent,
      favourite: issue.favorites,
      flagged: issue.flagged,
      ringed: ringed,
      onTap: () => Navigator.of(context).pushNamed('/issue', arguments: issue.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(child: PageBackdrop()),
        _buildContent(context),
      ],
    );
  }

  Widget _buildContent(BuildContext context) {
    final content = _buildLevel(context);
    if (!_hasRail) return content;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: content),
        AzRail(
          present: _letters.toSet(),
          picked: _picked,
          onJump: _jumpTo,
        ),
      ],
    );
  }

  // Everything but the side bar: the heading and the cards.
  Widget _buildLevel(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: EdgeInsets.fromLTRB(20, 16, _hasRail ? 8 : 20, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.filter.currentName.toUpperCase(), style: AppText.of(context).eyebrow()),
                    const SizedBox(height: 2),
                    Text(_countLabel(), style: AppText.of(context).countBig()),
                  ],
                ),
              ),
              if (widget.filter.path.isNotEmpty) _BackPill(onTap: () => Navigator.of(context).pop()),
            ],
          ),
        ),
        Expanded(child: _buildBody()),
      ],
    );
  }

  String _countLabel() {
    final n = _folders.length + _files.length;
    return '$n Item${n == 1 ? '' : 's'}';
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (_folders.isEmpty && _files.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              Theme.of(context).brightness == Brightness.light
                  ? 'assets/logo/logo-light.png'
                  : 'assets/logo/logo-dark.png',
              height: 56,
            ),
            const SizedBox(height: 12),
            const Text('No results', style: TextStyle(color: Colors.white38)),
          ],
        ),
      );
    }

    final picked = _picked;
    final ringed = picked == null ? -1 : _letters.indexOf(picked);
    final right = _hasRail ? 4.0 : 20.0;
    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final grid = _grid = cardGridDelegate(
            constraints.maxWidth - 20 - right,
            (width) => CoverCard.heightFor(context, width),
          );
          return GridView.builder(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(20, 0, right, 40),
            gridDelegate: grid,
            itemCount: _folders.length + _files.length,
            itemBuilder: (context, i) => CoverCard(
              key: i == ringed ? _target : null,
              data: i < _folders.length
                  ? _folderCard(_folders[i], ringed: i == ringed)
                  : _fileCard(_files[i - _folders.length], ringed: i == ringed),
            ),
          );
        },
      ),
    );
  }
}

class _BackPill extends StatelessWidget {
  final VoidCallback onTap;
  const _BackPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.of(context).accent,
      borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text('← Back', style: AppText.of(context).label(size: 13, color: Colors.white)),
        ),
      ),
    );
  }
}
