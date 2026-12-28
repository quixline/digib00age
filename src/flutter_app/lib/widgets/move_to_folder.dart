// The screen's side of "Move to a folder" (v2.8 Item 6): the wait while the
// comic is copied, and what came of it.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/download_mover.dart';
import '../theme/tokens.dart';

const _failed = "Couldn't move this comic. The download is unchanged.";

/// Moves the download of [issueId] into a folder the user chooses.
Future<MoveOutcome> moveToFolder(
    BuildContext context, DownloadMover mover, int issueId) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  DialogRoute<void>? wait;
  final result = await mover.move(issueId, onCopying: () {
    if (!navigator.mounted) return;
    wait = DialogRoute<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) => const _Moving(),
    );
    navigator.push(wait!);
  });
  // That route and no other: something opened from outside may have closed it.
  final shown = wait;
  if (shown != null && shown.isActive) navigator.removeRoute(shown);
  final message = switch (result.outcome) {
    MoveOutcome.moved => 'Moved to ${result.folder}',
    MoveOutcome.failed => _failed,
    MoveOutcome.cancelled => null,
  };
  if (message != null && messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }
  return result.outcome;
}

class _Moving extends StatelessWidget {
  const _Moving();

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // Android's Back doesn't close it either.
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: colors.surfaceCard,
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 16),
            Text('Moving…', style: AppText.of(context).label()),
          ],
        ),
      ),
    );
  }
}
