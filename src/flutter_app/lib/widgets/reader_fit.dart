// How big a page is drawn in the reader, as plain numbers so it can be tested
// without a screen (v2.13 Item 7). The Desktop Reader's `reader/layout.ts` is
// the same sums: zoom is relative to the fit, 1 being the page as the fit shows it.
import 'dart:math' as math;
import 'dart:ui';

enum ReaderFit {
  page('Fit page'),
  width('Fit width'),
  height('Fit height'),
  actual('Actual size');

  const ReaderFit(this.label);
  final String label;
}

/// What a page not seen yet is taken to be: a portrait page.
const unknownPage = Size(1000, 1500);

/// How much a page is scaled by the fit alone, in logical pixels per picture
/// pixel. Actual size is one picture pixel to one screen pixel. A window or page
/// with no size yet is left as it is.
double baseScale(ReaderFit fit, Size view, Size page, double pixelRatio) {
  if (view.width <= 0 || view.height <= 0 || page.width <= 0 || page.height <= 0) {
    return 1;
  }
  switch (fit) {
    case ReaderFit.page:
      return math.min(view.width / page.width, view.height / page.height);
    case ReaderFit.width:
      return view.width / page.width;
    case ReaderFit.height:
      return view.height / page.height;
    case ReaderFit.actual:
      return 1 / (pixelRatio <= 0 ? 1 : pixelRatio);
  }
}

/// The size the page is drawn at before any zoom.
Size drawnSize(ReaderFit fit, Size view, Size page, double pixelRatio) {
  final scale = baseScale(fit, view, page, pixelRatio);
  return Size(page.width * scale, page.height * scale);
}

/// What a page not seen yet is taken to be: the average of those seen (by width
/// and by height to width), or a portrait page if none has been.
Size typicalPage(Iterable<Size> seen) {
  final known = seen.where((s) => s.width > 0 && s.height > 0).toList();
  if (known.isEmpty) return unknownPage;
  final width = known.fold<double>(0, (sum, s) => sum + s.width) / known.length;
  final aspect =
      known.fold<double>(0, (sum, s) => sum + s.height / s.width) / known.length;
  return Size(width, width * aspect);
}

// A page that is a pixel or so too big is not worth scrolling.
const overflowSlack = 1.0;

/// Whether a page drawn at [drawn] is bigger than [view] along either axis.
bool overflows(Size view, Size drawn) =>
    drawn.width > view.width + overflowSlack ||
    drawn.height > view.height + overflowSlack;
