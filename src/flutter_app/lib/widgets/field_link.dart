// A genre, format, writer or artist on a series or issue page: each opens a
// list of everything that has it, as on the web.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/issue.dart';
import '../screens/browse_screen.dart' show BrowseFilter;
import '../theme/tokens.dart';
import 'nav_rail.dart' show NavKind;

const _fieldNames = {
  'genre': 'Genre',
  'format': 'Format',
  'writer': 'Writer',
  'artist': 'Artist',
};

/// Opens the library narrowed to [value] of [field]. [shown] is what to call a
/// value that isn't words, such as a person's id.
void openField(
  BuildContext context,
  String field,
  String value, {
  String? shown,
}) {
  Navigator.of(context).pushNamed(
    '/browse',
    arguments: BrowseFilter(
      kind: NavKind.all,
      label: '${_fieldNames[field]}: ${shown ?? value}',
      field: field,
      value: value,
    ),
  );
}

class GenreTag extends StatelessWidget {
  const GenreTag(this.label, {super.key, required this.onTap});

  final String label;
  /// Null for a plain label, where there is no server to list it (v2.18
  /// Item 6).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final corners = BorderRadius.circular(AppSpacing.radiusPill);
    return Material(
      color: colors.surfaceRaised,
      borderRadius: corners,
      child: InkWell(
        borderRadius: corners,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            border: Border.all(color: colors.border),
            borderRadius: corners,
          ),
          child: Text(
            label,
            style: AppText.of(
              context,
            ).meta(size: 12, color: colors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// "Writer  A, B": each name the server has a person for is a link. Nothing
/// where there are no names.
class CreditLine extends StatelessWidget {
  const CreditLine(this.role, this.field, this.people,
      {super.key, this.links = true});

  final String role;
  final String field;
  final List<Credit> people;
  /// False where there is no server to list a person's comics.
  final bool links;

  @override
  Widget build(BuildContext context) {
    if (people.isEmpty) return const SizedBox.shrink();
    final colors = AppColors.of(context);
    final text = AppText.of(context);
    final plain = text.label(size: 14, weight: FontWeight.w400);
    final link = plain.copyWith(color: colors.accentHover);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 52, child: Text(role, style: text.meta())),
          Expanded(
            child: Wrap(
              children: [
                for (final (at, person) in people.indexed) ...[
                  if (at > 0) Text(', ', style: plain),
                  if (person.id case final id? when links)
                    InkWell(
                      onTap: () =>
                          openField(context, field, '$id', shown: person.name),
                      child: Text(person.name, style: link),
                    )
                  else
                    Text(person.name, style: plain),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
