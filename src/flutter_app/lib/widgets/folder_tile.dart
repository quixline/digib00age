// A folder in folder view (v2.8 Item 3), laid out as the cover cards beside it.
import 'package:flutter/material.dart';

import '../services/local_files.dart';
import '../theme/tokens.dart';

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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
      child: Container(
        padding: const EdgeInsets.fromLTRB(3, 3, 3, 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          border: Border.all(color: colors.cardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: AppSpacing.coverRatio,
              child: Container(
                decoration: BoxDecoration(
                  color: colors.surfaceRaised,
                  borderRadius:
                      BorderRadius.circular(AppSpacing.radiusLg - 3),
                ),
                child: Icon(Icons.folder_outlined,
                    size: 56, color: colors.textSecondary),
              ),
            ),
            const SizedBox(height: 5),
            Text(tile.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.label(size: 13)),
            Text(folderWords(tile),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.meta(size: 11, color: colors.textSecondary)),
          ],
        ),
      ),
    );
  }
}
