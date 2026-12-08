import 'caption_formula_renderer.dart';
import 'caption_template.dart';
import 'caption_text_normalize.dart';
import 'game_info.dart';

/// The fixed text a caption template puts around its live slot (players,
/// verb, timing): dateline before, venue / credit after.
///
/// Worked out by rendering the template itself with a placeholder in the
/// slot, so it follows any template, built-in wire styles and custom
/// Structure formulas alike. Used to draw that fixed text quieter than the
/// sentence being built.
class CaptionFrame {
  const CaptionFrame({required this.before, required this.after});

  /// Template text ahead of the live slot (may be empty).
  final String before;

  /// Template text after the live slot (may be empty).
  final String after;

  static const _slot = 'Qzxv live caption slot';

  /// Renders [template] with a placeholder in the live slot and splits the
  /// result around it. Null when the template has no live slot.
  static CaptionFrame? of({
    required CaptionTemplate template,
    required GameInfo game,
    required CreditSampleAgency sampleAgency,
    String? sport,
    bool gettyNbaeNote = false,
  }) {
    var rendered = CaptionFormulaRenderer.render(
      template: template,
      game: game,
      sampleAgency: sampleAgency,
      captionOverride: _slot,
      sport: sport,
      applyGettyNoteVariant: true,
      gettyNbaeNote: gettyNbaeNote,
    );
    if (template.removeDiacritics) {
      rendered = CaptionTextNormalize.stripDiacritics(rendered);
    }
    final at = rendered.indexOf(_slot);
    if (at < 0) return null;
    return CaptionFrame(
      before: rendered.substring(0, at),
      after: rendered.substring(at + _slot.length),
    );
  }

  /// Where the template's fixed text sits in [text]: the end of the leading
  /// part and the start of the trailing part. Each side only counts when it
  /// matches [text] exactly (ignoring surrounding spaces), so hand-edited,
  /// freeform, or foreign captions are left alone rather than guessed at.
  ({int beforeEnd, int afterStart}) locate(String text) {
    var beforeEnd = 0;
    final lead = before.trimRight();
    if (lead.isNotEmpty && text.startsWith(lead)) {
      beforeEnd = lead.length;
      while (beforeEnd < text.length && text[beforeEnd] == ' ') {
        beforeEnd++;
      }
    }
    var afterStart = text.length;
    final tail = after.trim();
    final trimmed = text.trimRight();
    if (tail.isNotEmpty && trimmed.endsWith(tail)) {
      final start = trimmed.length - tail.length;
      if (start >= beforeEnd) afterStart = start;
    }
    // Nothing left between them means the caption is only template text
    // (no live slot filled) — don't dim the whole thing.
    if (afterStart <= beforeEnd) return (beforeEnd: 0, afterStart: text.length);
    return (beforeEnd: beforeEnd, afterStart: afterStart);
  }
}
