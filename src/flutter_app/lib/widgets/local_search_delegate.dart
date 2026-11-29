// Searching the files on this device by title or file name (v2.8 Item 2).
import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../services/local_files.dart';
import 'local_file_card.dart';
import 'status_badge.dart';

/// Closes with the file chosen, or null.
class LocalSearchDelegate extends SearchDelegate<LocalFile?> {
  LocalSearchDelegate(this.files);

  final List<LocalFile> files;

  @override
  List<Widget> buildActions(BuildContext context) =>
      [IconButton(icon: const Icon(Icons.clear), onPressed: () => query = '')];

  @override
  Widget buildLeading(BuildContext context) => IconButton(
      icon: const Icon(Icons.arrow_back),
      onPressed: () => close(context, null));

  @override
  Widget buildResults(BuildContext context) => _results(context);

  @override
  Widget buildSuggestions(BuildContext context) => _results(context);

  Widget _results(BuildContext context) {
    final found = searchFiles(files, query);
    if (found.isEmpty) return const Center(child: Text('No results'));
    return ListView.builder(
      itemCount: found.length,
      itemBuilder: (context, i) {
        final file = found[i];
        return ListTile(
          leading: SizedBox(
              width: 32, height: 44, child: LocalCover(file.coverPath)),
          title: Text(file.title, style: const TextStyle(fontSize: 14)),
          subtitle: Text(file.fileName),
          trailing: switch (file.status) {
            final status? => StatusBadge(status),
            null => null,
          },
          onTap: () => close(context, file),
        );
      },
    );
  }
}
