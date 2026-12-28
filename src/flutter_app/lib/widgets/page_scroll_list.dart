// The scroll-mode list shared by the streamed and downloaded readers (BUG-063).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// A vertical list of pages that can start at any of them and knows which one
/// is being read, whatever their heights and however late they load.
///
/// The list grows both ways from the page it starts at, so that page sits at
/// the top without having to guess how tall the ones before it are.
class PageScrollList extends StatefulWidget {
  final ScrollController controller;
  final int itemCount;
  final int initialIndex;
  /// Called when scrolling brings a different page into view; not for the
  /// starting page or for [PageScrollListState.jumpTo].
  final ValueChanged<int> onIndexChanged;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollPhysics? physics;

  const PageScrollList({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.initialIndex,
    required this.onIndexChanged,
    required this.itemBuilder,
    this.physics,
  });

  @override
  State<PageScrollList> createState() => PageScrollListState();
}

class PageScrollListState extends State<PageScrollList> {
  late int _start = widget.initialIndex;
  late int _index = widget.initialIndex;
  // Bumped by a jump, to build the list afresh around the new starting page.
  int _generation = 0;
  final _items = <int, GlobalKey>{};
  bool _forward = true;
  bool _reportDue = false;

  void jumpTo(int index) => setState(() {
        _start = _index = index;
        _generation++;
      });

  /// The page at height [y] of the visible area, if one is built there.
  int? indexAt(double y) {
    for (final index in _items.keys) {
      final edges = _edges(index);
      if (edges != null && y >= edges.$1 && y < edges.$2) return index;
    }
    return null;
  }

  // Where a built page starts and ends, relative to the visible area.
  (double, double)? _edges(int index) {
    final view = context.findRenderObject() as RenderBox?;
    final item = _items[index]?.currentContext?.findRenderObject() as RenderBox?;
    if (view == null || item == null || !item.attached) return null;
    final top = item.localToGlobal(Offset.zero, ancestor: view).dy;
    return (top, top + item.size.height);
  }

  bool _scrolled(ScrollUpdateNotification notification) {
    final delta = notification.scrollDelta ?? 0;
    if (delta != 0) _forward = delta > 0;
    if (!_reportDue) {
      _reportDue = true;
      // Pages are only at their new positions once this frame is laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    }
    return false;
  }

  void _report() {
    _reportDue = false;
    if (!mounted) return;
    final height = context.size!.height;
    final last = widget.itemCount - 1;
    final int? index;
    // The page in the middle of the screen, except that reaching either end of
    // the list counts as that page even if it is too short to get there.
    if (_forward && (_edges(last)?.$2 ?? double.infinity) <= height + 0.5) {
      index = last;
    } else if (!_forward && (_edges(0)?.$1 ?? double.negativeInfinity) >= -0.5) {
      index = 0;
    } else {
      index = indexAt(height / 2);
    }
    if (index == null || index == _index) return;
    _index = index;
    widget.onIndexChanged(index);
  }

  Widget _item(BuildContext context, int index) => KeyedSubtree(
        key: _items.putIfAbsent(index, GlobalKey.new),
        child: widget.itemBuilder(context, index),
      );

  @override
  Widget build(BuildContext context) {
    final centre = ValueKey(_generation);
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: _scrolled,
      child: CustomScrollView(
        key: ValueKey('pages $_generation'),
        controller: widget.controller,
        physics: widget.physics,
        center: centre,
        slivers: [
          // Earlier pages, laid out upwards from the starting one.
          SliverList.builder(
            itemCount: _start,
            itemBuilder: (context, i) => _item(context, _start - 1 - i),
          ),
          SliverList.builder(
            key: centre,
            itemCount: widget.itemCount - _start,
            itemBuilder: (context, i) => _item(context, _start + i),
          ),
        ],
      ),
    );
  }
}
