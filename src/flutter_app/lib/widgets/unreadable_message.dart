// What the reader says of a comic that can't be read (v2.9 Item 5): the same
// sentence, and hint, as the Local files page.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/archive_listing.dart';
import '../services/unreadable_wording.dart';

class UnreadableMessage extends StatelessWidget {
  const UnreadableMessage(this.reason, {super.key, required this.onBack});

  final UnreadableReason reason;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final wording = wordingFor(reason);
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("This comic can't be read",
                textAlign: TextAlign.center,
                style:
                    theme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Text(wording.sentence,
                textAlign: TextAlign.center, style: theme.bodyMedium),
            if (wording.hint case final hint?) ...[
              const SizedBox(height: 6),
              Text(hint, textAlign: TextAlign.center, style: theme.bodyMedium),
            ],
            const SizedBox(height: 16),
            TextButton(onPressed: onBack, child: const Text('Back')),
          ],
        ),
      ),
    );
  }
}
