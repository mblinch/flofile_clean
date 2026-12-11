import 'dart:async';

import 'package:flutter/material.dart';

import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';

Color _blue(double a) => FfTokens.accentHover.withValues(alpha: a);

/// On the open photo: its caption was written by Claude and has not been
/// checked. Verify drops the mark and opens the next one to check.
class AiCaptionReviewPill extends StatefulWidget {
  const AiCaptionReviewPill({
    super.key,
    required this.controller,
    required this.path,
  });

  final CaptionV2Controller controller;
  final String path;

  @override
  State<AiCaptionReviewPill> createState() => _AiCaptionReviewPillState();
}

class _AiCaptionReviewPillState extends State<AiCaptionReviewPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final left = c.aiCaptionsToReview;
    return Tooltip(
      waitDuration: const Duration(milliseconds: 350),
      message: 'Claude wrote this caption. Check the players, verb and '
          'timing, then Verify.\nSaving it yourself also counts as checked.'
          '${left > 1 ? '\n$left captions by Claude to check.' : ''}',
      child: Container(
        height: 24,
        padding: const EdgeInsets.only(left: 8, right: 2),
        decoration: BoxDecoration(
          color: _blue(0.16),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: _blue(0.6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome_rounded, size: 12, color: _blue(1)),
            const SizedBox(width: 5),
            Text(
              'Written by Claude',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: _blue(1),
              ),
            ),
            const SizedBox(width: 6),
            MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => unawaited(c.verifyAndNextAiCaption()),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: 18,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: BoxDecoration(
                    color: _blue(_hover ? 0.75 : 0.5),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_rounded,
                          size: 12, color: ffAdapt(Colors.white)),
                      const SizedBox(width: 3),
                      Text(
                        'Verify',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: ffAdapt(Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small sparkle on a thumbnail whose caption Claude wrote and nobody has
/// checked yet.
class AiCaptionBadge extends StatelessWidget {
  const AiCaptionBadge({super.key, this.size = 16});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Written by Claude: needs checking',
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _blue(0.9),
          shape: BoxShape.circle,
          border: Border.all(color: ffAdapt(Colors.white), width: 1.2),
          boxShadow: [BoxShadow(color: _blue(0.5), blurRadius: 6)],
        ),
        child: Icon(
          Icons.auto_awesome_rounded,
          size: size * 0.62,
          color: ffAdapt(Colors.white),
        ),
      ),
    );
  }
}
