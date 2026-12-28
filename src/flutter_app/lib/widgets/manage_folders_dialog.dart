// "Manage folders" (v2.8 Item 3): the folders added on the tablet, and adding
// or removing one.
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/device_location.dart';
import '../services/folder_service.dart';
import '../theme/tokens.dart';
import '../services/error_log.dart';

const folderAlreadyIncluded = 'That folder is already included.';

/// Shows the dialog. [onChanged] is called once a folder has been added or
/// removed, so that the page behind can catch up.
Future<void> showManageFolders(
  BuildContext context,
  FolderService folders, {
  required VoidCallback onChanged,
}) =>
    showDialog<void>(
      context: context,
      builder: (_) =>
          ManageFoldersDialog(folders: folders, onChanged: onChanged),
    );

class ManageFoldersDialog extends StatefulWidget {
  const ManageFoldersDialog(
      {super.key, required this.folders, required this.onChanged});

  final FolderService folders;
  final VoidCallback onChanged;

  @override
  State<ManageFoldersDialog> createState() => _ManageFoldersDialogState();
}

class _ManageFoldersDialogState extends State<ManageFoldersDialog> {
  List<FolderState> _states = const [];
  // A folder is being added or removed.
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // A listing under way may change what is shown.
    unawaited(widget.folders.settled.then((_) => _load()));
  }

  Future<void> _load() async {
    try {
      final states = await widget.folders.states();
      if (mounted) setState(() => _states = states);
    } catch (_) {
      // What was shown stays.
    }
  }

  Future<void> _change(Future<String?> Function() change) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    try {
      message = await change();
    } catch (e) {
      ErrorLog.warn('folders', "A change to the watched folders couldn't be saved", e);
      message = "That couldn't be saved.";
    }
    // The page is told even if the dialog has been closed meanwhile.
    widget.onChanged();
    await _load();
    if (mounted) {
      setState(() {
        _busy = false;
        _message = message;
      });
    }
  }

  Future<void> _add() => _change(() async =>
      await widget.folders.add() == AddResult.alreadyIncluded
          ? folderAlreadyIncluded
          : null);

  Future<void> _remove(String tree) => _change(() async {
        await widget.folders.remove(tree);
        return null;
      });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd));
    return Dialog(
      backgroundColor: colors.surfaceCard,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                      child: Text('Folders on this tablet',
                          style: text.label(size: 20))),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, color: colors.textSecondary),
                  ),
                ],
              ),
              for (final state in _states)
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.border),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                folderLabel(
                                    state.folder.tree, state.folder.name),
                                style: text.label()),
                            _FolderLine(state),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _remove(state.folder.tree),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.textPrimary,
                          side: BorderSide(color: colors.borderStrong),
                          minimumSize: const Size(0, 40),
                          shape: shape,
                        ),
                        child: const Text('Remove'),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                "Removing a folder doesn't delete any files, and your reading "
                "places are kept. The whole Download folder can't be added, "
                'only a folder inside it.',
                style: text.secondary(size: 12),
              ),
              if (_message case final message?) ...[
                const SizedBox(height: 10),
                Text(message,
                    style: text.label(size: 13, color: colors.textPrimary)),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _add,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.accent,
                  foregroundColor: colors.onAccent,
                  minimumSize: const Size.fromHeight(44),
                  shape: shape,
                ),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Add a folder'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// How many files a folder holds, or that it can't be reached.
class _FolderLine extends StatelessWidget {
  const _FolderLine(this.state);

  final FolderState state;

  @override
  Widget build(BuildContext context) {
    final text = AppText.of(context);
    if (!state.reachable) {
      final light = Theme.of(context).brightness == Brightness.light;
      return Text("Can't be reached. Is the card in the tablet?",
          style: text.secondary(
              size: 12,
              // Amber can't be read on the light theme's pale surfaces.
              color: light ? const Color(0xFF8A5300) : Colors.amber));
    }
    final count = state.fileCount;
    return Text('$count ${count == 1 ? 'file' : 'files'}',
        style: text.secondary(size: 12));
  }
}
