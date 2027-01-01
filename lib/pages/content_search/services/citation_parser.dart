import 'package:PiliPlus/pages/content_search/models/llm_config.dart';

abstract final class CitationParser {
  // Matches e.g. [BV1ab411c7mD 02:35], [BV1ab411c7mD P2 02:35],
  // [BV1ab411c7mD 1:02:03], [BV1ab411c7mD @ 02:35], [BV1ab411c7mD 02:35-03:00],
  // and fullwidth colon.
  static final _citationRegex = RegExp(
    r'\[(BV1[0-9A-Za-z]{9})(?:\s+[Pp](\d{1,3}))?\s*(?:@\s*|\+\s*|,\s*)?(\d{1,2})[:：](\d{2})(?:[:：](\d{2}))?(?:\s*[-~～]\s*\d{1,2}[:：]\d{2}(?:[:：]\d{2})?)?\]',
    caseSensitive: false,
  );

  static String formatTimestamp(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final h = safe ~/ 3600;
    final m = (safe % 3600) ~/ 60;
    final s = safe % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  static List<CitationSegment> parse(
    String text, {
    Map<String, int> videoDurationsSec = const {},
    Map<String, Map<int, int>> videoPartDurationsSec = const {},
  }) {
    if (text.isEmpty) return const [];
    final segments = <CitationSegment>[];
    var cursor = 0;

    for (final match in _citationRegex.allMatches(text)) {
      if (match.start > cursor) {
        segments.add(
          CitationTextSegment(text.substring(cursor, match.start)),
        );
      }

      final raw = match.group(0)!;
      final bvidRaw = match.group(1)!;
      final bvid = 'BV${bvidRaw.substring(2)}';
      final partRaw = match.group(2);
      final part = partRaw != null ? int.tryParse(partRaw) : null;
      final g1 = int.tryParse(match.group(3) ?? '');
      final g2 = int.tryParse(match.group(4) ?? '');
      final g3Raw = match.group(5);
      final g3 = g3Raw != null ? int.tryParse(g3Raw) : null;

      int? seconds;
      if (g1 != null && g2 != null) {
        if (g3 != null) {
          if (g2 < 60 && g3 < 60) {
            seconds = g1 * 3600 + g2 * 60 + g3;
          }
        } else if (g2 < 60) {
          seconds = g1 * 60 + g2;
        }
      }

      final partDuration = part != null
          ? (videoPartDurationsSec[bvid]?[part] ??
                videoPartDurationsSec[bvidRaw]?[part])
          : null;
      final duration =
          partDuration ??
          videoDurationsSec[bvid] ??
          videoDurationsSec[bvidRaw];
      final outOfBounds =
          duration != null &&
          duration > 0 &&
          seconds != null &&
          seconds > duration + 10;

      if (seconds == null || outOfBounds || (part != null && part <= 0)) {
        segments.add(CitationTextSegment(raw));
      } else {
        segments.add(
          CitationLinkSegment(
            raw: raw,
            bvid: bvid,
            part: part,
            seconds: seconds,
            displayTime: formatTimestamp(seconds),
          ),
        );
      }

      cursor = match.end;
    }

    if (cursor < text.length) {
      segments.add(CitationTextSegment(text.substring(cursor)));
    }
    return segments;
  }
}
