import 'dart:io';

import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;
  late Box<String> box;
  late DateTime fakeNow;
  late ContentSearchCache cache;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pili-cs-cache-test-');
    Hive.init(tempDir.path);
    box = await Hive.openBox<String>('contentSearchCacheTest');
    fakeNow = DateTime(2026, 12, 1, 12);
    cache = ContentSearchCache(box: box, now: () => fakeNow);
  });

  tearDown(() async {
    await box.close();
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('meta TTL expires after 7 days', () async {
    final meta = CachedVideoMeta(
      bvid: 'BV1ab411c7mD',
      title: 'Test Video',
      tags: const ['tag1'],
      tagsFetched: true,
      fetchedAtMs: fakeNow.millisecondsSinceEpoch,
    );
    await cache.putMeta(meta);
    expect(cache.getMeta('BV1ab411c7mD')?.title, 'Test Video');

    fakeNow = fakeNow.add(const Duration(days: 6, hours: 23));
    expect(cache.getMeta('BV1ab411c7mD'), isNotNull);

    fakeNow = fakeNow.add(const Duration(hours: 2));
    expect(cache.getMeta('BV1ab411c7mD'), isNull);
  });

  test('content TTL expires after 30 days and merges per source', () async {
    await cache.mergeContent(
      bvid: 'BV1ab411c7mD',
      cid: 1001,
      updater: (cur) => cur.copyWith(
        subtitleCues: const [
          SubtitleCue(from: 1, to: 3, content: 'hello world'),
        ],
        subtitleLan: 'ai-zh',
        subtitleVia: 'track',
        subtitleFetchedAtMs: fakeNow.millisecondsSinceEpoch,
      ),
    );
    await cache.mergeContent(
      bvid: 'BV1ab411c7mD',
      cid: 1001,
      updater: (cur) => cur.copyWith(
        summary: '视频总结内容',
        summaryFetchedAtMs: fakeNow.millisecondsSinceEpoch,
      ),
    );

    final merged = cache.getContent('BV1ab411c7mD', 1001)!;
    expect(merged.subtitleCues?.length, 1);
    expect(merged.summary, '视频总结内容');
    expect(cache.hasFreshSubtitle(merged), isTrue);
    expect(cache.hasFreshSummary(merged), isTrue);

    fakeNow = fakeNow.add(const Duration(days: 29, hours: 23));
    expect(cache.getContent('BV1ab411c7mD', 1001), isNotNull);

    fakeNow = fakeNow.add(const Duration(hours: 2));
    expect(cache.getContent('BV1ab411c7mD', 1001), isNull);
  });

  test('negative cache expires after 24 hours', () async {
    await cache.mergeContent(
      bvid: 'BV1neg411c7mD',
      cid: 2001,
      updater: (cur) => cur.copyWith(
        subtitleMissingAtMs: fakeNow.millisecondsSinceEpoch,
        summaryMissingAtMs: fakeNow.millisecondsSinceEpoch,
      ),
    );
    final fresh = cache.getContent('BV1neg411c7mD', 2001);
    expect(cache.hasNegativeSubtitle(fresh), isTrue);
    expect(cache.hasNegativeSummary(fresh), isTrue);

    fakeNow = fakeNow.add(const Duration(hours: 25));
    final aged = cache.getContent('BV1neg411c7mD', 2001);
    expect(aged, isNotNull); // entry itself still within 30d
    expect(cache.hasNegativeSubtitle(aged), isFalse);
    expect(cache.hasNegativeSummary(aged), isFalse);
  });

  test('recovers from corrupted JSON, prunes expired entries, and supports clear', () async {
    await box.put('meta:BV1bad411c7mD', '{not valid json');
    await box.put('src:BV1bad411c7mD_1', '[]');
    expect(cache.getMeta('BV1bad411c7mD'), isNull);
    expect(cache.getContent('BV1bad411c7mD', 1), isNull);

    await cache.putMeta(
      CachedVideoMeta(
        bvid: 'BV1good11c7mD',
        title: 'Fresh',
        fetchedAtMs: fakeNow.millisecondsSinceEpoch,
      ),
    );
    final pruned = await cache.pruneExpired();
    expect(pruned, 2);
    expect(cache.getStats().metaCount, 1);

    await cache.clearAll();
    expect(cache.getStats().metaCount, 0);
    expect(cache.getStats().contentCount, 0);
  });

  test('loadAllValidCachedVideos includes orphaned valid content entries', () async {
    await cache.mergeContent(
      bvid: 'BV1orph11c7mD',
      cid: 3001,
      part: 1,
      updater: (cur) => cur.copyWith(
        summary: '独立缓存的总结',
        summaryFetchedAtMs: fakeNow.millisecondsSinceEpoch,
      ),
    );
    final bundles = cache.loadAllValidCachedVideos();
    expect(bundles.length, 1);
    expect(bundles.first.meta.bvid, 'BV1orph11c7mD');
    expect(bundles.first.contents.first.summary, '独立缓存的总结');
  });

  test('refreshing summary does not extend expired subtitle TTL', () async {
    final t0 = fakeNow.millisecondsSinceEpoch;
    await cache.mergeContent(
      bvid: 'BV1ttl411c7mD',
      cid: 4001,
      part: 1,
      updater: (cur) => cur.copyWith(
        subtitleCues: const [SubtitleCue(from: 1, to: 2, content: '旧字幕独有词')],
        subtitleLan: 'zh-CN',
        subtitleVia: 'track',
        subtitleFetchedAtMs: t0,
      ),
    );
    // Day 20: add summary -> updates updatedAtMs.
    fakeNow = fakeNow.add(const Duration(days: 20));
    await cache.mergeContent(
      bvid: 'BV1ttl411c7mD',
      cid: 4001,
      part: 1,
      updater: (cur) => cur.copyWith(
        summary: '较新的总结',
        summaryFetchedAtMs: fakeNow.millisecondsSinceEpoch,
      ),
    );
    // Day 31: subtitle is expired (>30d), summary is only 11d old.
    fakeNow = fakeNow.add(const Duration(days: 11));
    final content = cache.getContent('BV1ttl411c7mD', 4001);
    expect(content, isNotNull);
    expect(content!.subtitleCues, isNull);
    expect(content.summary, '较新的总结');

    final bundles = cache.loadAllValidCachedVideos();
    expect(bundles.single.contents.single.subtitleCues, isNull);
    expect(bundles.single.contents.single.summary, '较新的总结');

    final rewritten = await cache.pruneExpired();
    expect(rewritten, 1);
  });
}
