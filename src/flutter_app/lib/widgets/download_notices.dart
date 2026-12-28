// Shown on opening a download whose comic on the server no longer matches it.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

enum ChangedChoice { keep, downloadAgain }

enum DifferentChoice { keep, remove, replace }

/// The server's copy has a different number of pages. Dismissing means keep.
Future<ChangedChoice> showChangedCopyNotice(
    BuildContext context, String title) async {
  final choice = await _ask<ChangedChoice>(
    context,
    title: "The server's copy has changed",
    text: '$title on your server has a different number of pages from the copy '
        'on this tablet.',
    choices: const {
      'Keep this copy': ChangedChoice.keep,
      'Download again': ChangedChoice.downloadAgain,
    },
  );
  return choice ?? ChangedChoice.keep;
}

/// The server's issue may be another comic altogether. Dismissing means keep.
Future<DifferentChoice> showDifferentComicNotice(BuildContext context) async {
  final choice = await _ask<DifferentChoice>(
    context,
    title: 'This may be a different comic',
    text: 'The issue on your server no longer matches this download, so reading '
        "progress isn't being synced. Removing or replacing the download "
        "discards progress that hasn't been sent.",
    choices: const {
      'Keep for now': DifferentChoice.keep,
      'Remove download': DifferentChoice.remove,
      'Replace download': DifferentChoice.replace,
    },
  );
  return choice ?? DifferentChoice.keep;
}

Future<T?> _ask<T>(
  BuildContext context, {
  required String title,
  required String text,
  required Map<String, T> choices,
}) =>
    showDialog<T>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          for (final MapEntry(key: label, value: choice) in choices.entries)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, choice),
              child: Text(label),
            ),
        ],
      ),
    );
