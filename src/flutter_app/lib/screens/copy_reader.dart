// Finds the file on this device for a matched issue, then reads it, or streams
// the issue if no copy can be opened (v2.8 Item 5).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../services/download_service.dart';
import '../services/local_cbz_service.dart';
import '../services/settings_service.dart';
import '../services/sync_service.dart';
import '../services/sync_store.dart';
import 'reader_screen.dart';

typedef _Copy = ({String location, String name});

class CopyReader extends StatefulWidget {
  const CopyReader({
    super.key,
    required this.issueId,
    required this.fingerprint,
    required this.api,
    required this.settings,
    required this.localCbz,
    required this.downloads,
    required this.syncStore,
    required this.sync,
  });

  final int issueId;

  /// What the issue's copy on this device must still be.
  final String fingerprint;
  final ApiService api;
  final SettingsService settings;
  final LocalCbzService localCbz;
  final DownloadService downloads;
  final SyncStore syncStore;
  final SyncService sync;

  @override
  State<CopyReader> createState() => _CopyReaderState();
}

class _CopyReaderState extends State<CopyReader> {
  late final Future<_Copy?> _found = _find();

  // The first listed file that opens and still has the same pages: one may have
  // been overwritten since it was matched.
  Future<_Copy?> _find() async {
    for (final copy
        in await widget.sync.copies!.locations(widget.fingerprint)) {
      try {
        await widget.localCbz.open(copy.location);
        try {
          if (widget.localCbz.fingerprint(copy.location) ==
              widget.fingerprint) {
            return copy;
          }
        } finally {
          widget.localCbz.close(copy.location);
        }
      } catch (_) {
        // The next one may open.
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Copy?>(
        future: _found,
        builder: (context, found) {
          if (found.connectionState != ConnectionState.done) {
            return const Scaffold(
              backgroundColor: Colors.black,
              body: Center(child: CircularProgressIndicator()),
            );
          }
          final copy = found.data;
          if (copy == null) {
            return ReaderScreen(
                issueId: widget.issueId,
                api: widget.api,
                settings: widget.settings,
                sync: widget.sync);
          }
          return LocalReaderScreen(
            filePath: copy.location,
            name: copy.name,
            settings: widget.settings,
            localCbz: widget.localCbz,
            library: widget.sync.copies!.library,
            files: widget.sync.copies!.files,
            syncStore: widget.syncStore,
            downloads: widget.downloads,
            syncService: widget.sync,
          );
        },
      );
}
