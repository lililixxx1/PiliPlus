import 'dart:math' as math;

import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';

typedef CompiledPattern = ({
  List<String> tokens,
  RegExp? regex,
  String? error,
});

abstract final class ContentMatcher {
  static final _whitespaceRegex = RegExp(r'\s+');
  static const double _maxCueMergeGapSec = 2.0;
  static const double _contextWindowSec = 8.0;

  static CompiledPattern compile(
    String pattern, {
    required bool isRegex,
  }) {
    final trimmed = pattern.trim();
    if (trimmed.isEmpty) {
      return (tokens: const [], regex: null, error: null);
    }
    if (isRegex) {
      try {
        final reg = RegExp(trimmed, caseSensitive: false, multiLine: true);
        return (tokens: const [], regex: reg, error: null);
      } on FormatException catch (e) {
        return (
          tokens: const [],
          regex: null,
          error: '正则表达式无效: ${e.message}',
        );
      }
    }
    final tokens = trimmed
        .split(_whitespaceRegex)
        .where((e) => e.isNotEmpty)
        .toList();
    final uniqueLower = <String>{};
    final deduped = <String>[];
    for (final token in tokens) {
      if (uniqueLower.add(token.toLowerCase())) {
        deduped.add(token);
      }
    }
    return (tokens: deduped, regex: null, error: null);
  }

  static List<HighlightSegment> buildHighlights(
    String text, {
    required String pattern,
    required bool isRegex,
  }) {
    if (text.isEmpty) return const [];
    final compiled = compile(pattern, isRegex: isRegex);
    if (compiled.error != null) {
      return [HighlightSegment(text: text, isMatch: false)];
    }

    final ranges = <(int, int)>[];
    if (isRegex) {
      final reg = compiled.regex;
      if (reg == null) return [HighlightSegment(text: text, isMatch: false)];
      for (final match in reg.allMatches(text)) {
        if (match.end > match.start) {
          ranges.add((match.start, match.end));
        }
      }
    } else {
      if (compiled.tokens.isEmpty) {
        return [HighlightSegment(text: text, isMatch: false)];
      }
      final lowerText = text.toLowerCase();
      for (final token in compiled.tokens) {
        final lowerToken = token.toLowerCase();
        var start = 0;
        while (start < lowerText.length) {
          final idx = lowerText.indexOf(lowerToken, start);
          if (idx == -1) break;
          ranges.add((idx, idx + lowerToken.length));
          start = idx + math.max(lowerToken.length, 1);
        }
      }
    }

    if (ranges.isEmpty) {
      return [HighlightSegment(text: text, isMatch: false)];
    }

    ranges.sort((a, b) {
      final cmp = a.$1.compareTo(b.$1);
      return cmp != 0 ? cmp : b.$2.compareTo(a.$2);
    });

    final merged = <(int, int)>[ranges.first];
    for (var i = 1; i < ranges.length; i++) {
      final prev = merged.last;
      final curr = ranges[i];
      if (curr.$1 <= prev.$2) {
        merged[merged.length - 1] = (prev.$1, math.max(prev.$2, curr.$2));
      } else {
        merged.add(curr);
      }
    }

    final segments = <HighlightSegment>[];
    var cursor = 0;
    for (final (start, end) in merged) {
      if (start > cursor) {
        segments.add(
          HighlightSegment(
            text: text.substring(cursor, start),
            isMatch: false,
          ),
        );
      }
      segments.add(
        HighlightSegment(
          text: text.substring(start, end),
          isMatch: true,
        ),
      );
      cursor = end;
    }
    if (cursor < text.length) {
      segments.add(
        HighlightSegment(
          text: text.substring(cursor),
          isMatch: false,
        ),
      );
    }
    return segments;
  }

  static List<ContentHit> matchVideo({
    required String pattern,
    required bool isRegex,
    required Set<ContentSource> enabledSources,
    required ContentSearchCandidate candidate,
    CachedVideoMeta? meta,
    List<CachedVideoContent> contents = const [],
    bool summaryFallbackOnly = false,
    int maxHits = 20,
  }) {
    final compiled = compile(pattern, isRegex: isRegex);
    if (compiled.error != null) return const [];
    if (!isRegex && compiled.tokens.isEmpty) return const [];
    if (isRegex && compiled.regex == null) return const [];

    final hits = <ContentHit>[];
    final matchedTokensInVideo = <String>{};

    List<String> findMatchedKeywords(String text) {
      if (text.isEmpty) return const [];
      if (isRegex) {
        final m = compiled.regex!.firstMatch(text);
        if (m == null) return const [];
        final val = m.group(0) ?? '';
        return val.isNotEmpty ? [val] : const [];
      }
      final lower = text.toLowerCase();
      final matched = <String>[];
      for (final token in compiled.tokens) {
        if (lower.contains(token.toLowerCase())) {
          matched.add(token);
        }
      }
      return matched;
    }

    // Subtitle matching (single cue + cross-cue merge when gap <= 2s).
    if (enabledSources.contains(ContentSource.subtitle)) {
      for (final partContent in contents) {
        final cues = partContent.subtitleCues;
        if (cues == null || cues.isEmpty) continue;
        final singleHitByCue = <int, ContentHit>{};
        final matchedKeywordsByCue = <int, Set<String>>{};
        final mergedHits = <ContentHit>[];
        final subsumedCueIndices = <int>{};

        for (var i = 0; i < cues.length; i++) {
          final cue = cues[i];
          final kw = findMatchedKeywords(cue.content);
          if (kw.isNotEmpty) {
            matchedKeywordsByCue[i] = kw.map((e) => e.toLowerCase()).toSet();
            matchedTokensInVideo.addAll(matchedKeywordsByCue[i]!);
            singleHitByCue[i] = ContentHit(
              source: .subtitle,
              part: partContent.part,
              cid: partContent.cid,
              fromSec: cue.from,
              toSec: cue.to,
              content: cue.content.trim(),
              context: _buildCueContext(cues, i, i),
              via: partContent.subtitleVia,
              matchedKeywords: kw,
            );
          }
        }

        // Check adjacent cue pairs separated by <= 2.0s for cross-cue phrases.
        for (var i = 0; i < cues.length - 1; i++) {
          if (subsumedCueIndices.contains(i) ||
              subsumedCueIndices.contains(i + 1)) {
            continue;
          }
          final a = cues[i];
          final b = cues[i + 1];
          if (b.from - a.to > _maxCueMergeGapSec) continue;
          final combined = '${a.content.trim()} ${b.content.trim()}'.trim();
          final kw = findMatchedKeywords(combined);
          if (kw.isEmpty) continue;
          final kwLower = kw.map((e) => e.toLowerCase()).toSet();
          final existingA = matchedKeywordsByCue[i] ?? const <String>{};
          final existingB = matchedKeywordsByCue[i + 1] ?? const <String>{};
          final coversNewToken = kwLower.any(
            (k) => !existingA.contains(k) && !existingB.contains(k),
          );
          final combinesSplitTokens =
              !isRegex &&
              existingA.isNotEmpty &&
              existingB.isNotEmpty &&
              kwLower.length > existingA.length &&
              kwLower.length > existingB.length;
          final spanMatchesAcross =
              isRegex &&
              !singleHitByCue.containsKey(i) &&
              !singleHitByCue.containsKey(i + 1);
          if (coversNewToken || combinesSplitTokens || spanMatchesAcross) {
            matchedTokensInVideo.addAll(kwLower);
            subsumedCueIndices
              ..add(i)
              ..add(i + 1);
            mergedHits.add(
              ContentHit(
                source: .subtitle,
                part: partContent.part,
                cid: partContent.cid,
                fromSec: a.from,
                toSec: b.to,
                content: combined,
                context: _buildCueContext(cues, i, i + 1),
                via: partContent.subtitleVia,
                matchedKeywords: kw,
              ),
            );
          }
        }

        for (final entry in singleHitByCue.entries) {
          if (!subsumedCueIndices.contains(entry.key)) {
            hits.add(entry.value);
          }
        }
        hits.addAll(mergedHits);
      }
    }

    // AI summary & outline matching.
    if (enabledSources.contains(ContentSource.summary)) {
      for (final partContent in contents) {
        if (summaryFallbackOnly &&
            (partContent.subtitleCues?.isNotEmpty ?? false)) {
          continue;
        }
        final summary = partContent.summary;
        if (summary != null && summary.isNotEmpty) {
          final kw = findMatchedKeywords(summary);
          if (kw.isNotEmpty) {
            matchedTokensInVideo.addAll(kw.map((e) => e.toLowerCase()));
            hits.add(
              ContentHit(
                source: .summary,
                part: partContent.part,
                cid: partContent.cid,
                fromSec: 0,
                toSec: 0,
                content: _extractExcerpt(summary, pattern, isRegex),
                matchedKeywords: kw,
              ),
            );
          }
        }
        for (final section in partContent.outlines ?? const <OutlineSection>[]) {
          final firstTs = section.parts.firstOrNull?.timestamp;
          if (section.title.isNotEmpty) {
            final kw = findMatchedKeywords(section.title);
            if (kw.isNotEmpty) {
              matchedTokensInVideo.addAll(kw.map((e) => e.toLowerCase()));
              hits.add(
                ContentHit(
                  source: .summary,
                  part: partContent.part,
                  cid: partContent.cid,
                  fromSec: firstTs?.toDouble(),
                  content: section.title.trim(),
                  matchedKeywords: kw,
                ),
              );
            }
          }
          for (final partItem in section.parts) {
            final kw = findMatchedKeywords(partItem.content);
            if (kw.isNotEmpty) {
              matchedTokensInVideo.addAll(kw.map((e) => e.toLowerCase()));
              hits.add(
                ContentHit(
                  source: .summary,
                  part: partContent.part,
                  cid: partContent.cid,
                  fromSec: partItem.timestamp.toDouble(),
                  content: partItem.content.trim(),
                  matchedKeywords: kw,
                ),
              );
            }
          }
        }
      }
    }

    // Title & description matching.
    final fallbackCid = meta?.pages.firstOrNull?.cid ?? candidate.cid ?? 0;
    if (enabledSources.contains(ContentSource.desc)) {
      final title = (meta?.title.isNotEmpty ?? false)
          ? meta!.title
          : candidate.title;
      final desc = (meta?.desc.isNotEmpty ?? false)
          ? meta!.desc
          : candidate.desc;

      if (title.isNotEmpty) {
        final kw = findMatchedKeywords(title);
        if (kw.isNotEmpty) {
          matchedTokensInVideo.addAll(kw.map((e) => e.toLowerCase()));
          hits.add(
            ContentHit(
              source: .desc,
              part: 1,
              cid: fallbackCid,
              content: title.trim(),
              matchedKeywords: kw,
            ),
          );
        }
      }
      if (desc.isNotEmpty) {
        final kw = findMatchedKeywords(desc);
        if (kw.isNotEmpty) {
          matchedTokensInVideo.addAll(kw.map((e) => e.toLowerCase()));
          hits.add(
            ContentHit(
              source: .desc,
              part: 1,
              cid: fallbackCid,
              content: _extractExcerpt(desc, pattern, isRegex),
              matchedKeywords: kw,
            ),
          );
        }
      }
    }

    // Video tags matching.
    if (enabledSources.contains(ContentSource.tag) && meta != null) {
      for (final tag in meta.tags) {
        if (tag.isEmpty) continue;
        final kw = findMatchedKeywords(tag);
        if (kw.isNotEmpty) {
          matchedTokensInVideo.addAll(kw.map((e) => e.toLowerCase()));
          hits.add(
            ContentHit(
              source: .tag,
              part: 1,
              cid: fallbackCid,
              content: tag.trim(),
              matchedKeywords: kw,
            ),
          );
        }
      }
    }

    if (hits.isEmpty) return const [];

    // Video-level AND check for multi-token keyword mode.
    if (!isRegex) {
      for (final token in compiled.tokens) {
        if (!matchedTokensInVideo.contains(token.toLowerCase())) {
          return const [];
        }
      }
    }

    hits.sort((a, b) {
      final pCmp = _sourcePriority(a.source).compareTo(_sourcePriority(b.source));
      if (pCmp != 0) return pCmp;
      final partCmp = a.part.compareTo(b.part);
      if (partCmp != 0) return partCmp;
      return (a.fromSec ?? -1).compareTo(b.fromSec ?? -1);
    });

    if (maxHits > 0 && hits.length > maxHits) {
      return hits.sublist(0, maxHits);
    }
    return hits;
  }

  static int _sourcePriority(ContentSource source) => switch (source) {
    .subtitle => 0,
    .summary => 1,
    .desc => 2,
    .tag => 3,
  };

  static String _buildCueContext(
    List<SubtitleCue> cues,
    int startIdx,
    int endIdx,
  ) {
    final minTime = cues[startIdx].from - _contextWindowSec;
    final maxTime = cues[endIdx].to + _contextWindowSec;
    final buf = StringBuffer();
    for (final cue in cues) {
      if (cue.to < minTime) continue;
      if (cue.from > maxTime) break;
      final text = cue.content.trim();
      if (text.isEmpty) continue;
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(text);
    }
    return buf.toString();
  }

  static String _extractExcerpt(
    String text,
    String pattern,
    bool isRegex, {
    int maxLen = 140,
  }) {
    final cleaned = text.replaceAll('\r', ' ').replaceAll('\n', ' ').trim();
    if (cleaned.length <= maxLen) return cleaned;
    final highlights = buildHighlights(
      cleaned,
      pattern: pattern,
      isRegex: isRegex,
    );
    var firstMatchPos = 0;
    var cursor = 0;
    for (final seg in highlights) {
      if (seg.isMatch) {
        firstMatchPos = cursor;
        break;
      }
      cursor += seg.text.length;
    }
    final half = maxLen ~/ 2;
    var start = math.max(0, firstMatchPos - half);
    var end = math.min(cleaned.length, start + maxLen);
    if (end - start < maxLen) {
      start = math.max(0, end - maxLen);
    }
    final prefix = start > 0 ? '…' : '';
    final suffix = end < cleaned.length ? '…' : '';
    return '$prefix${cleaned.substring(start, end).trim()}$suffix';
  }
}
