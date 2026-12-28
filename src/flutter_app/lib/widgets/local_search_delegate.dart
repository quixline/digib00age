// Searching the files on this device by title or file name (v2.8 Item 2).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/local_file.dart';
import '../services/local_files.dart';
import 'local_file_card.dart';
import 'search_grid.dart';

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
    // The page's own cards, in a grid (v2.18 Item 10).
    return SearchGrid(
      count: found.length,
      heightFor: LocalFileCard.heightFor,
      itemBuilder: (context, i) => LocalFileCard(
          file: found[i], onTap: () => close(context, found[i])),
    );
  }
}
