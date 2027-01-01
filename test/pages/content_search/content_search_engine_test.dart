import 'dart:io';

import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/content_bili_api.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_cache.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_engine.dart';
import 'package:PiliPlus/pages/content_search/services/fetch_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class _FakeContentBiliApi implements ContentBiliApi {
  int metaCalls = 0;
  int subtitleTrackCalls = 0;
  int summaryCalls = 0;
  int historyCalls = 0;
  final List<ContentFetchAccountSelection> seenAccountSelections = [];

  bool returnUnauthorizedOnLoginApis = false;
  bool returnRiskOnMeta = false;
  bool returnEmptySubtitleTrack = false;
  bool returnConclusionFallback = false;
  bool returnQueuedThenReady = false;
  int _queuedCount = 0;

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> searchAll({
    required String keyword,
    required int page,
    ArchiveFilterType order = .totalrank,
    VideoDurationType duration = .all,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    seenAccountSelections.add(accountSelection);
    return const ScheduledApiResponse.ok(
      CandidatePageResult(
        items: [
          ContentSearchCandidate(
            bvid: 'BV1aa411c7mD',
            aid: 1,
            title: '视频一',
            upName: 'UP1',
            play: 5000,
          ),
          ContentSearchCandidate(
            bvid: 'BV1bb411c7mD',
            aid: 2,
            title: '视频二',
            upName: 'UP2',
            play: 1200,
          ),
        ],
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> searchUp({
    required int mid,
    required String keyword,
    required int page,
    ArchiveFilterType order = .pubdate,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    seenAccountSelections.add(accountSelection);
    return const ScheduledApiResponse.ok(
      CandidatePageResult(
        items: [ContentSearchCandidate(bvid: 'BV1aa411c7mD', title: 'UP视频')],
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listFavFolder({
    required int mediaId,
    required String keyword,
    required int page,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  }) async {
    seenAccountSelections.add(accountSelection);
    return const ScheduledApiResponse.ok(
      CandidatePageResult(
        items: [ContentSearchCandidate(bvid: 'BV1aa411c7mD', title: '收藏视频')],
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listWatchLater({
    required String keyword,
    required int page,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  }) async {
    seenAccountSelections.add(accountSelection);
    return const ScheduledApiResponse.ok(
      CandidatePageResult(
        items: [ContentSearchCandidate(bvid: 'BV1aa411c7mD', title: '稍后再看视频')],
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listHistory({
    int? maxOid,
    int? viewAt,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  }) async {
    seenAccountSelections.add(accountSelection);
    historyCalls++;
    if (historyCalls == 1) {
      return const ScheduledApiResponse.ok(
        CandidatePageResult(
          items: [ContentSearchCandidate(bvid: 'BV1aa411c7mD', title: '历史1')],
          hasMore: true,
          nextMaxOid: 100,
          nextViewAt: 200,
        ),
      );
    }
    return const ScheduledApiResponse.ok(
      CandidatePageResult(
        items: [ContentSearchCandidate(bvid: 'BV1bb411c7mD', title: '历史2')],
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listSeason({
    int? mid,
    required int id,
    required bool isSeries,
    required int page,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    return const ScheduledApiResponse.ok(
      CandidatePageResult(
        items: [ContentSearchCandidate(bvid: 'BV1aa411c7mD', title: '合集视频')],
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<CachedVideoMeta>> fetchVideoMeta({
    required String bvid,
    required int nowMs,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    metaCalls++;
    seenAccountSelections.add(accountSelection);
    if (returnRiskOnMeta) {
      return const ScheduledApiResponse.failed(
        failureKind: .riskControl,
        code: -412,
      );
    }
    return ScheduledApiResponse.ok(
      CachedVideoMeta(
        bvid: bvid,
        aid: bvid == 'BV1aa411c7mD' ? 1 : 2,
        title: bvid == 'BV1aa411c7mD' ? '视频一标题' : '视频二标题',
        desc: '这里有基础简介关键词',
        upName: 'UP',
        duration: 300,
        pages: [
          VideoPageMeta(
            page: 1,
            cid: bvid == 'BV1aa411c7mD' ? 101 : 202,
            duration: 300,
          ),
        ],
        fetchedAtMs: nowMs,
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<List<String>>> fetchVideoTags({
    required String bvid,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    return const ScheduledApiResponse.ok(['技术', '教程']);
  }

  @override
  Future<ScheduledApiResponse<SubtitleFetchResult>> fetchSubtitleTracks({
    required String bvid,
    int? aid,
    required int cid,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    subtitleTrackCalls++;
    if (returnUnauthorizedOnLoginApis) {
      return const ScheduledApiResponse.failed(
        failureKind: .unauthorized,
        code: -101,
      );
    }
    if (returnEmptySubtitleTrack) {
      return const ScheduledApiResponse.ok(
        SubtitleFetchResult(tracks: [], via: 'track'),
      );
    }
    return ScheduledApiResponse.ok(
      SubtitleFetchResult(
        tracks: [
          Subtitle(
            id: 1,
            lan: 'ai-zh',
            isAi: true,
            subtitleUrl: '//aisubtitle.hdslb.com/mock.json',
          ),
        ],
        via: 'dm_grpc',
      ),
    );
  }

  @override
  Future<ScheduledApiResponse<List<SubtitleCue>>> downloadSubtitleJson({
    required String subtitleUrl,
  }) async {
    return const ScheduledApiResponse.ok([
      SubtitleCue(from: 42.0, to: 45.0, content: '这里提到了核心算法量子纠缠'),
    ]);
  }

  @override
  Future<ScheduledApiResponse<AiConclusionParseResult>> fetchAiConclusion({
    required String bvid,
    required int cid,
    int? upMid,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    summaryCalls++;
    if (returnUnauthorizedOnLoginApis) {
      return const ScheduledApiResponse.failed(
        failureKind: .unauthorized,
        code: -101,
      );
    }
    if (returnQueuedThenReady && _queuedCount == 0) {
      _queuedCount++;
      return const ScheduledApiResponse.ok(
        AiConclusionParseResult(status: .queued, code: 1, stid: '0'),
      );
    }
    return ScheduledApiResponse.ok(
      AiConclusionParseResult(
        status: .available,
        summary: '总结提及量子纠缠概念',
        outlines: const [
          OutlineSection(
            title: '重点',
            parts: [OutlinePart(timestamp: 40, content: '量子纠缠原理')],
          ),
        ],
        fallbackCues: returnConclusionFallback
            ? const [SubtitleCue(from: 61.0, to: 64.0, content: '兜底字幕量子纠缠')]
            : const [],
      ),
    );
  }
}

void main() {
  late Directory tempDir;
  late Box<String> box;
  late ContentSearchCache cache;
  late _FakeContentBiliApi fakeApi;
  late ContentSearchEngine engine;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pili-cs-engine-test-');
    Hive.init(tempDir.path);
    box = await Hive.openBox<String>('contentSearchEngineTest');
    cache = ContentSearchCache(box: box, now: () => DateTime(2026, 12, 1));
    fakeApi = _FakeContentBiliApi();
    engine = ContentSearchEngine(
      api: fakeApi,
      cache: cache,
      now: () => DateTime(2026, 12, 1),
      delay: (_) async {},
      minApiInterval: Duration.zero,
      jitterMax: Duration.zero,
      backoffDelays: const [Duration.zero, Duration.zero],
    );
  });

  tearDown(() async {
    await box.close();
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('online search populates cache and second search hits cache with zero meta/sub calls', () async {
    const opts = ContentSearchOptions(
      query: '量子纠缠',
      scope: .all,
      accountSelection: ContentFetchAccountSelection.specific(8888),
    );

    final first = await engine.search(opts);
    expect(first.results.length, 2);
    expect(first.results.first.hits.first.via, 'dm_grpc');
    expect(fakeApi.seenAccountSelections.every((e) => e.mid == 8888), isTrue);
    final metaCallsAfterFirst = fakeApi.metaCalls;
    final subCallsAfterFirst = fakeApi.subtitleTrackCalls;
    final sumCallsAfterFirst = fakeApi.summaryCalls;

    final second = await engine.search(opts);
    expect(second.results.length, 2);
    expect(fakeApi.metaCalls, metaCallsAfterFirst);
    expect(fakeApi.subtitleTrackCalls, subCallsAfterFirst);
    expect(fakeApi.summaryCalls, sumCallsAfterFirst);

    final offline = await engine.search(opts.copyWith(cacheOnly: true));
    expect(offline.cacheOnly, isTrue);
    expect(offline.networkRequests, 0);
    expect(offline.results.length, 2);
  });

  test('history scope paginates cursor properly', () async {
    final rep = await engine.search(
      const ContentSearchOptions(
        query: '量子纠缠',
        scope: .history,
        maxPages: 2,
      ),
    );
    expect(fakeApi.historyCalls, 2);
    expect(rep.candidatesCount, 2);
    expect(rep.results.length, 2);
  });

  test('promotes AI conclusion fallback cues when subtitle track is missing', () async {
    fakeApi
      ..returnEmptySubtitleTrack = true
      ..returnConclusionFallback = true
      ..returnQueuedThenReady = true;

    final rep = await engine.search(
      const ContentSearchOptions(
        query: '兜底字幕',
        scope: .bvids,
        scopeTarget: 'BV1aa411c7mD',
      ),
    );
    expect(rep.results.length, 1);
    expect(rep.results.first.hits.first.via, 'conclusion');
    expect(rep.results.first.hits.first.progressMs, 61000);
    expect(fakeApi.summaryCalls, 2); // queued -> retry once
  });

  test('degrades to desc search when login expires (-101)', () async {
    fakeApi.returnUnauthorizedOnLoginApis = true;
    final rep = await engine.search(
      const ContentSearchOptions(
        query: '基础简介',
        scope: .bvids,
        scopeTarget: 'BV1aa411c7mD',
      ),
    );
    expect(rep.stoppedReason, ContentSearchStopReason.loginExpired);
    expect(rep.results.length, 1);
    expect(rep.results.first.hits.first.source, ContentSource.desc);
  });

  test('zero hits still returns recalled candidatePool', () async {
    final rep = await engine.search(
      const ContentSearchOptions(query: '完全不存在的关键词', scope: .all),
    );
    expect(rep.results, isEmpty);
    expect(rep.candidatePool.length, 2);
  });

  test('risk control circuit breaker stops search cleanly', () async {
    fakeApi.returnRiskOnMeta = true;
    final rep = await engine.search(
      const ContentSearchOptions(query: '量子纠缠', scope: .all),
    );
    expect(rep.stoppedReason, ContentSearchStopReason.riskControlCircuitBreaker);
    expect(rep.results, isEmpty);
  });

  test('anonymous mode blocks private toview and history pools', () async {
    for (final privateScope in const [
      ContentSearchScope.toview,
      ContentSearchScope.history,
    ]) {
      final rep = await engine.search(
        ContentSearchOptions(
          query: '量子纠缠',
          scope: privateScope,
          accountSelection: const ContentFetchAccountSelection.anonymous(),
        ),
      );
      expect(rep.candidatesCount, 0);
      expect(rep.results, isEmpty);
      expect(rep.errors, isNotEmpty);
      expect(rep.errors.first.message, contains('匿名模式无法读取'));
    }
    expect(fakeApi.historyCalls, 0);
  });

  test('cacheOnly enforces scope filtering and rejects unsupported or empty targets', () async {
    final nowMs = DateTime(2026, 12, 1).millisecondsSinceEpoch;
    await cache.putMeta(
      CachedVideoMeta(
        bvid: 'BV1upA11c7mD',
        title: 'UP A 视频',
        upMid: 1001,
        desc: '公共关键词',
        fetchedAtMs: nowMs,
      ),
    );
    await cache.putMeta(
      CachedVideoMeta(
        bvid: 'BV1upB11c7mD',
        title: 'UP B 视频',
        upMid: 2002,
        desc: '公共关键词',
        fetchedAtMs: nowMs,
      ),
    );

    final upRep = await engine.search(
      const ContentSearchOptions(
        query: '公共关键词',
        scope: .up,
        scopeTarget: '1001',
        cacheOnly: true,
      ),
    );
    expect(upRep.results.map((e) => e.bvid).toList(), ['BV1upA11c7mD']);

    final badBvRep = await engine.search(
      const ContentSearchOptions(
        query: '公共关键词',
        scope: .bvids,
        scopeTarget: 'invalid',
        cacheOnly: true,
      ),
    );
    expect(badBvRep.results, isEmpty);
    expect(badBvRep.errors, isNotEmpty);

    final histRep = await engine.search(
      const ContentSearchOptions(
        query: '公共关键词',
        scope: .history,
        cacheOnly: true,
      ),
    );
    expect(histRep.results, isEmpty);
    expect(histRep.errors.first.message, contains('仅缓存模式暂不支持'));
  });

  test('summaryFallbackOnly skips cached summary when fresh subtitle exists', () async {
    final nowMs = DateTime(2026, 12, 1).millisecondsSinceEpoch;
    await cache.putMeta(
      CachedVideoMeta(
        bvid: 'BV1fb111c7mD',
        title: '测试回退',
        pages: const [VideoPageMeta(page: 1, cid: 555)],
        fetchedAtMs: nowMs,
      ),
    );
    await cache.mergeContent(
      bvid: 'BV1fb111c7mD',
      cid: 555,
      part: 1,
      updater: (cur) => cur.copyWith(
        subtitleCues: const [
          SubtitleCue(from: 1, to: 3, content: '字幕里没有那个词'),
        ],
        subtitleLan: 'zh-CN',
        subtitleVia: 'track',
        subtitleFetchedAtMs: nowMs,
        summary: '只有总结里才有的独特词',
        summaryFetchedAtMs: nowMs,
      ),
    );

    final skipped = await engine.search(
      const ContentSearchOptions(
        query: '独特词',
        scope: .bvids,
        scopeTarget: 'BV1fb111c7mD',
        cacheOnly: true,
        summaryFallbackOnly: true,
      ),
    );
    expect(skipped.results, isEmpty);

    final matched = await engine.search(
      const ContentSearchOptions(
        query: '独特词',
        scope: .bvids,
        scopeTarget: 'BV1fb111c7mD',
        cacheOnly: true,
        summaryFallbackOnly: false,
      ),
    );
    expect(matched.results.length, 1);
  });
}
