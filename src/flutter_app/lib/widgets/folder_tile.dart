// A folder in folder view (v2.8 Item 3), laid out as the cover cards beside it.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/local_files.dart';
import '../theme/tokens.dart';
import 'card_face.dart';

/// "2 folders · 4 files", leaving out folders where there are none.
String folderWords(FolderEntryTile tile) {
  final folders = tile.folderCount;
  final files = tile.fileCount;
  return [
    if (folders > 0) '$folders ${folders == 1 ? 'folder' : 'folders'}',
    '$files ${files == 1 ? 'file' : 'files'}',
  ].join(' · ');
}

class FolderTile extends StatelessWidget {
  const FolderTile({super.key, required this.tile, required this.onTap});

  final FolderEntryTile tile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    return GridFace(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CoverBox(
            key: const Key('grid-cover'),
            child: ColoredBox(
              color: colors.surfaceRaised,
              child: Icon(
                Icons.folder_outlined,
                size: 56,
                color: colors.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tile.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.label(size: 13.5),
          ),
          const SizedBox(height: 3),
          Text(
            folderWords(tile),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.meta(color: colors.textSecondary),
          ),
        ],
      ),
    );
  }
}
