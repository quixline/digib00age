// Searching the server's library (v2.18 Items 9 and 10).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/series.dart';
import '../services/api_service.dart';
import '../services/sorting.dart';
import '../theme/tokens.dart';
import 'cover_card.dart';
import 'search_grid.dart';

/// The card picked (a single comic or a series), what had been searched for,
/// and how far down the results were.
typedef SearchPick = ({int anchorId, bool single, String query, double offset});

/// Closes with the result picked, or null.
class ComicSearchDelegate extends SearchDelegate<SearchPick?> {
  ComicSearchDelegate({required this.api, this.back})
      : _returning = back != null;

  final ApiService api;

  /// What was picked last time, when coming back from its page.
  final SearchPick? back;
  bool _returning;

  @override
  List<Widget> buildActions(BuildContext context) => [
    // New words are wanted next: the keyboard comes with them.
    IconButton(
      icon: const Icon(Icons.clear),
      onPressed: () {
        query = '';
        showSuggestions(context);
      },
    ),
  ];

  @override
  Widget buildLeading(BuildContext context) =>
      IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => close(context, null));

  @override
  Widget buildResults(BuildContext context) => _results(context);

  @override
  Widget buildSuggestions(BuildContext context) {
    // Back from a page, the results show as they were left, without the
    // keyboard over them.
    if (_returning) {
      _returning = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => showResults(context));
      return const SizedBox.shrink();
    }
    if (query.length < 2) {
      return Center(
        child: Text('Type at least 2 characters…',
            style: TextStyle(color: AppColors.of(context).textMuted)),
      );
    }
    return _results(context);
  }

  Widget _results(BuildContext context) {
    if (query.length < 2) return const SizedBox.shrink();
    final words = query;
    return _Results(
      key: ValueKey(words),
      api: api,
      query: words,
      offset: back?.query == words ? back!.offset : 0,
      onPick: (card, offset) => close(context, (
        anchorId: card.seriesAnchorId,
        single: card.formatGroup == 'Singles',
        query: words,
        offset: offset,
      )),
    );
  }
}

// One search's cards, asked for once however often the screen is rebuilt.
class _Results extends StatefulWidget {
  const _Results({
    super.key,
    required this.api,
    required this.query,
    required this.offset,
    required this.onPick,
  });

  final ApiService api;
  final String query;
  final double offset;
  final void Function(Series card, double offset) onPick;

  @override
  State<_Results> createState() => _ResultsState();
}

class _ResultsState extends State<_Results> {
  late final Future<List<Series>> _cards =
      widget.api.getLibrary(q: widget.query).then(bestMatchFirst);
  late final _scroll = ScrollController(initialScrollOffset: widget.offset);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Series>>(
      future: _cards,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(child: Text(snap.error.toString(), style: const TextStyle(color: Colors.redAccent)));
        }
        final cards = snap.data ?? const <Series>[];
        if (cards.isEmpty) return const _Nothing();
        return SearchGrid(
          count: cards.length,
          controller: _scroll,
          heightFor: CoverCard.heightFor,
          itemBuilder: (context, i) => CoverCard(
            data: seriesCard(
              cards[i],
              baseUrl: widget.api.baseUrl,
              onTap: () => widget.onPick(cards[i], _scroll.offset),
            ),
          ),
        );
      },
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            Theme.of(context).brightness == Brightness.light
                ? 'assets/logo/logo-light.png'
                : 'assets/logo/logo-dark.png',
            height: 56,
          ),
          const SizedBox(height: 12),
          Text('No results',
              style: TextStyle(color: AppColors.of(context).textMuted)),
        ],
      ),
    );
  }
}
