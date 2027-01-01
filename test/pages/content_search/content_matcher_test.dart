import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/services/content_matcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sampleCandidate = ContentSearchCandidate(
    bvid: 'BV1ab411c7mD',
    title: 'Dart Async Deep Dive',
    desc: 'Learn Flutter isolate and streaming patterns.',
  );

  const sampleMeta = CachedVideoMeta(
    bvid: 'BV1ab411c7mD',
    aid: 12345,
    title: 'Dart Async Deep Dive',
    desc: 'Learn Flutter isolate and streaming patterns.',
    pages: [VideoPageMeta(page: 1, cid: 1001, duration: 600)],
    tags: ['Flutter', 'Dart语言', '性能优化'],
    tagsFetched: true,
    fetchedAtMs: 1000,
  );

  const sampleContent = CachedVideoContent(
    bvid: 'BV1ab411c7mD',
    cid: 1001,
    part: 1,
    subtitleCues: [
      SubtitleCue(from: 10.0, to: 12.0, content: '欢迎来到本期视频'),
      SubtitleCue(from: 12.5, to: 15.0, content: '今天讲正当防卫的'),
      SubtitleCue(from: 15.4, to: 18.0, content: '构成要件与边界'),
      SubtitleCue(from: 30.0, to: 33.0, content: '最后做个总结回顾'),
    ],
    summary: '本期详细分析正当防卫的法律要件',
    outlines: [
      OutlineSection(
        title: '核心要点',
        parts: [
          OutlinePart(timestamp: 12, content: '正当防卫构成要件'),
        ],
      ),
    ],
    updatedAtMs: 1000,
  );

  group('ContentMatcher.compile', () {
    test('splits whitespace tokens and deduplicates case-insensitively', () {
      final res = ContentMatcher.compile('Dart  flutter DART', isRegex: false);
      expect(res.error, isNull);
      expect(res.tokens, ['Dart', 'flutter']);
    });

    test('reports error on invalid regex', () {
      final res = ContentMatcher.compile('[unclosed(', isRegex: true);
      expect(res.error, isNotNull);
      expect(res.regex, isNull);
    });
  });

  group('ContentMatcher.buildHighlights', () {
    test('merges overlapping matches and preserves case', () {
      final segs = ContentMatcher.buildHighlights(
        'Flutter and dartlang flutter',
        pattern: 'flutter dart lang',
        isRegex: false,
      );
      final matched = segs.where((e) => e.isMatch).map((e) => e.text).toList();
      expect(matched, ['Flutter', 'dartlang', 'flutter']);
      expect(segs.map((e) => e.text).join(), 'Flutter and dartlang flutter');
    });

    test('supports regex highlight', () {
      final segs = ContentMatcher.buildHighlights(
        '模型 v2.5 和 v3.0 对比',
        pattern: r'v\d+\.\d+',
        isRegex: true,
      );
      expect(
        segs.where((e) => e.isMatch).map((e) => e.text).toList(),
        ['v2.5', 'v3.0'],
      );
    });
  });

  group('ContentMatcher.matchVideo', () {
    test('performs video-level AND across different sources', () {
      final hits = ContentMatcher.matchVideo(
        pattern: '正当防卫 性能优化',
        isRegex: false,
        enabledSources: ContentSource.all,
        candidate: sampleCandidate,
        meta: sampleMeta,
        contents: const [sampleContent],
      );
      expect(hits, isNotEmpty);
      expect(hits.first.source, ContentSource.subtitle);
      expect(hits.last.source, ContentSource.tag);

      final missing = ContentMatcher.matchVideo(
        pattern: '正当防卫 不存在的词',
        isRegex: false,
        enabledSources: ContentSource.all,
        candidate: sampleCandidate,
        meta: sampleMeta,
        contents: const [sampleContent],
      );
      expect(missing, isEmpty);
    });

    test('merges adjacent cues within 2s and builds ±8s context', () {
      final hits = ContentMatcher.matchVideo(
        pattern: '正当防卫 构成要件',
        isRegex: false,
        enabledSources: const {ContentSource.subtitle},
        candidate: sampleCandidate,
        meta: sampleMeta,
        contents: const [sampleContent],
      );
      expect(hits.length, 1);
      expect(hits.first.fromSec, 12.5);
      expect(hits.first.toSec, 18.0);
      expect(hits.first.progressMs, 12500);
      expect(hits.first.content, '今天讲正当防卫的 构成要件与边界');
      expect(hits.first.context, contains('欢迎来到本期视频'));
      expect(hits.first.context, isNot(contains('最后做个总结回顾')));
    });

    test('does not merge cues separated by more than 2s', () {
      const gapContent = CachedVideoContent(
        bvid: 'BV1ab411c7mD',
        cid: 1001,
        subtitleCues: [
          SubtitleCue(from: 1.0, to: 2.0, content: '第一句苹果'),
          SubtitleCue(from: 5.0, to: 6.0, content: '第二句香蕉'),
        ],
        updatedAtMs: 1000,
      );
      final hits = ContentMatcher.matchVideo(
        pattern: '苹果.*香蕉',
        isRegex: true,
        enabledSources: const {ContentSource.subtitle},
        candidate: sampleCandidate,
        meta: sampleMeta,
        contents: const [gapContent],
      );
      expect(hits, isEmpty);
    });

    test('sorts hits by source priority subtitle > summary > desc > tag', () {
      final hits = ContentMatcher.matchVideo(
        pattern: 'dart|正当防卫|flutter',
        isRegex: true,
        enabledSources: ContentSource.all,
        candidate: sampleCandidate,
        meta: sampleMeta,
        contents: const [sampleContent],
      );
      final priorities = hits.map((h) => h.source.index).toList();
      for (var i = 1; i < priorities.length; i++) {
        expect(priorities[i] >= priorities[i - 1], isTrue);
      }
    });
  });
}
