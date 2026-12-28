// What a search found, the server's or this device's: a count, then the cards
// in the library's grid (v2.18 Item 10).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import 'card_face.dart';
import 'cover_card.dart' show titlesWords;

class SearchGrid extends StatelessWidget {
  const SearchGrid({
    super.key,
    required this.count,
    required this.heightFor,
    required this.itemBuilder,
    this.controller,
  });

  final int count;
  final double Function(BuildContext context, double width) heightFor;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(20),
          child: Text(titlesWords(count), style: AppText.of(context).countBig()),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => GridView.builder(
              controller: controller,
              // The keyboard covers half the tablet: it goes on a scroll.
              keyboardDismissBehavior:
                  ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
              gridDelegate: cardGridDelegate(
                constraints.maxWidth - 40,
                (width) => heightFor(context, width),
              ),
              itemCount: count,
              itemBuilder: itemBuilder,
            ),
          ),
        ),
      ],
    );
  }
}
