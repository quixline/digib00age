// The cover, blurred and faint, behind the top of a series or issue page. A
// series page darkens it and fades it into the page below; an issue page's is
// the web's (frontend/css/style.css .issue-backdrop).
import 'dart:ui' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../theme/tokens.dart';
import '../services/server_images.dart';

class BlurredBackdrop extends StatelessWidget {
  final String imageUrl;
  const BlurredBackdrop({
    super.key,
    required this.imageUrl,
    this.issue = false,
  });

  /// An issue page's: barely blurred, fading in from the top and out again.
  final bool issue;

  @override
  Widget build(BuildContext context) {
    if (issue) return _issuePage(context);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Opacity(
            opacity: 0.28,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4),
              child: CachedNetworkImage(
                imageUrl: imageUrl,
                cacheManager: serverCoverCache,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
          Container(color: Colors.black.withValues(alpha: 0.45)),
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, AppColors.of(context).canvas],
                stops: const [0.3, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _issuePage(BuildContext context) {
    final colors = AppColors.of(context);
    return IgnorePointer(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Opacity(
              opacity: colors.backdropOpacity,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: colors.backdropBlur,
                  sigmaY: colors.backdropBlur,
                ),
                // From the top of the cover, where its title art is.
                child: CachedNetworkImage(
                  imageUrl: imageUrl,
                  cacheManager: serverCoverCache,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  errorWidget: (_, _, _) => const SizedBox(),
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    colors.canvas,
                    colors.canvas.withValues(alpha: 0),
                    colors.canvas,
                  ],
                  stops: const [0, 0.3, 1],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
