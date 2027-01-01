import 'dart:math' as math;

import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/content_bili_api.dart';
import 'package:PiliPlus/pages/content_search/services/content_matcher.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_cache.dart';
import 'package:PiliPlus/pages/content_search/services/fetch_scheduler.dart';

class SingleVideoReadResult {
  const SingleVideoReadResult({
    required this.meta,
    this.content,
    required this.notes,
    this.error,
  });

  final CachedVideoMeta? meta;
  final CachedVideoContent? content;
  final List<String> notes;
  final String? error;
}

class ContentSearchEngine {
  ContentSearchEngine({
    required this.api,
    required this.cache,
    DateTime Function()? now,
    this.delay,
    this.nextInt,
    this.onRefreshWbiKeys,
    this.queuedSummaryRetryDelay = const Duration(seconds: 4),
    this.minApiInterval = const Duration(milliseconds: 350),
    this.jitterMax = const Duration(milliseconds: 250),
    this.backoffDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 15),
    ],
  }) : _now = now ?? DateTime.now;

  final ContentBiliApi api;
  final ContentSearchCache cache;
  final DateTime Function() _now;
  final Future<void> Function(Duration)? delay;
  final int Function(int max)? nextInt;
  final Future<void> Function()? onRefreshWbiKeys;
  final Duration queuedSummaryRetryDelay;
  final Duration minApiInterval;
  final Duration jitterMax;
  final List<Duration> backoffDelays;

  int get _nowMs => _now().millisecondsSinceEpoch;

  Future<ContentSearchReport> search(
    ContentSearchOptions options, {
    void Function(ContentSearchProgress progress)? onProgress,
    FetchScheduler? schedulerOverride,
  }) async {
    final stopwatch = Stopwatch()..start();
    final matchPattern = options.effectiveMatchPattern;
    final compiled = ContentMatcher.compile(
      matchPattern,
      isRegex: options.isRegex,
    );
    if (compiled.error != null) {
      return ContentSearchReport(
        query: options.query,
        matchPattern: matchPattern,
        isRegex: options.isRegex,
        cacheOnly: options.cacheOnly,
        candidatesCount: 0,
        fetchedCount: 0,
        cacheHits: 0,
        cacheMisses: 0,
        networkRequests: 0,
        results: const [],
        candidatePool: const [],
        errors: [
          ContentSearchError(stage: 'compile', message: compiled.error!),
        ],
        durationMs: stopwatch.elapsedMilliseconds,
      );
    }

    if (options.cacheOnly) {
      return _searchCacheOnly(options, matchPattern, stopwatch, onProgress);
    }

    final scheduler =
        schedulerOverride ??
        FetchScheduler(
          maxConcurrency: options.effectiveConcurrency,
          requestBudget: options.requestBudget,
          minApiInterval: minApiInterval,
          jitterMax: jitterMax,
          backoffDelays: backoffDelays,
          delay: delay,
          nextInt: nextInt,
          onRefreshWbiKeys: onRefreshWbiKeys,
        );
    final errors = <ContentSearchError>[];

    onProgress?.call(
      const ContentSearchProgress(
        stage: '正在收集候选视频…',
        processed: 0,
        total: 0,
        hitVideos: 0,
        cacheHits: 0,
        networkRequests: 0,
      ),
    );

    final candidatePool = await _collectCandidates(
      options,
      scheduler,
      errors,
    );
    if (candidatePool.isEmpty) {
      return ContentSearchReport(
        query: options.query,
        matchPattern: matchPattern,
        isRegex: options.isRegex,
        cacheOnly: false,
        candidatesCount: 0,
        fetchedCount: 0,
        cacheHits: 0,
        cacheMisses: 0,
        networkRequests: scheduler.requestsUsed,
        results: const [],
        candidatePool: const [],
        errors: errors,
        stoppedReason: scheduler.stopReason,
        durationMs: stopwatch.elapsedMilliseconds,
      );
    }

    var processed = 0;
    var fetchedCount = 0;
    var cacheHits = 0;
    var cacheMisses = 0;
    var hitVideos = 0;
    var partsBudgetRemaining = options.maxPartsBudget;

    final poolResults = await scheduler.runPool<ContentSearchCandidate, VideoSearchResult?>(
      candidatePool,
      (candidate) async {
        if (scheduler.shouldStop) return null;
        final notes = <String>[];
        var usedCache = false;
        var didNetwork = false;

        var meta = cache.getMeta(candidate.bvid);
        if (meta != null) {
          usedCache = true;
          cacheHits++;
        } else {
          cacheMisses++;
          didNetwork = true;
          final metaRes = await scheduler.executeApi(
            () => api.fetchVideoMeta(
              bvid: candidate.bvid,
              nowMs: _nowMs,
              accountSelection: options.accountSelection,
            ),
          );
          if (metaRes.isOk && metaRes.data != null) {
            meta = metaRes.data!;
            await cache.putMeta(meta);
          } else {
            errors.add(
              ContentSearchError(
                bvid: candidate.bvid,
                stage: 'meta',
                code: metaRes.code,
                message: metaRes.message ?? '获取视频详情失败',
              ),
            );
          }
        }

        // Fetch tags when enabled and not yet fetched (do not cache failures).
        if (meta != null &&
            options.sources.contains(ContentSource.tag) &&
            !meta.tagsFetched &&
            !scheduler.shouldStop) {
          didNetwork = true;
          final tagRes = await scheduler.executeApi(
            () => api.fetchVideoTags(
              bvid: candidate.bvid,
              accountSelection: options.accountSelection,
            ),
          );
          if (tagRes.isOk && tagRes.data != null) {
            meta = meta.copyWith(tags: tagRes.data!, tagsFetched: true);
            await cache.putMeta(meta);
          } else {
            errors.add(
              ContentSearchError(
                bvid: candidate.bvid,
                stage: 'tag',
                code: tagRes.code,
                message: tagRes.message ?? '获取标签失败',
              ),
            );
          }
        }

        final contents = <CachedVideoContent>[];
        final pages = meta?.pages ?? const <VideoPageMeta>[];
        final pagesToCheck = <VideoPageMeta>[];
        if (pages.isNotEmpty) {
          if (options.includeAllParts) {
            final takeCount = math.min(pages.length, partsBudgetRemaining);
            if (takeCount > 0) {
              pagesToCheck.addAll(pages.take(takeCount));
              partsBudgetRemaining -= takeCount;
            }
          } else {
            pagesToCheck.add(pages.first);
          }
        }

        final needSubtitle = options.sources.contains(ContentSource.subtitle);
        final needSummary = options.sources.contains(ContentSource.summary);

        for (final pageMeta in pagesToCheck) {
          if (scheduler.shouldStop) break;
          if (!needSubtitle && !needSummary) break;

          final res = await _fetchPartContent(
            bvid: candidate.bvid,
            aid: meta?.aid ?? candidate.aid,
            upMid: meta?.upMid ?? candidate.upMid,
            pageMeta: pageMeta,
            needSubtitle: needSubtitle,
            needSummary: needSummary,
            summaryFallbackOnly: options.summaryFallbackOnly,
            accountSelection: options.accountSelection,
            scheduler: scheduler,
            errors: errors,
            notes: notes,
          );
          if (res.usedCache) {
            usedCache = true;
            cacheHits++;
          }
          if (res.didNetwork) {
            didNetwork = true;
            cacheMisses++;
          }
          if (res.content != null) {
            contents.add(res.content!);
          }
        }

        if (didNetwork) fetchedCount++;

        final hits = ContentMatcher.matchVideo(
          pattern: matchPattern,
          isRegex: options.isRegex,
          enabledSources: options.sources,
          candidate: candidate,
          meta: meta,
          contents: contents,
          summaryFallbackOnly: options.summaryFallbackOnly,
          maxHits: options.maxHitsPerVideo,
        );

        processed++;
        if (hits.isNotEmpty) hitVideos++;
        onProgress?.call(
          ContentSearchProgress(
            stage: '正在检索内容…',
            processed: processed,
            total: candidatePool.length,
            hitVideos: hitVideos,
            cacheHits: cacheHits,
            networkRequests: scheduler.requestsUsed,
            currentTitle: meta?.title ?? candidate.title,
          ),
        );

        if (hits.isEmpty) return null;
        return VideoSearchResult(
          candidate: candidate,
          meta: meta,
          hits: hits,
          notes: notes,
          fromCache: usedCache && !didNetwork,
        );
      },
    );

    final matched = poolResults.whereType<VideoSearchResult>().toList();

    return ContentSearchReport(
      query: options.query,
      matchPattern: matchPattern,
      isRegex: options.isRegex,
      cacheOnly: false,
      candidatesCount: candidatePool.length,
      fetchedCount: fetchedCount,
      cacheHits: cacheHits,
      cacheMisses: cacheMisses,
      networkRequests: scheduler.requestsUsed,
      results: matched,
      candidatePool: candidatePool,
      errors: errors,
      stoppedReason: scheduler.stopReason,
      durationMs: stopwatch.elapsedMilliseconds,
    );
  }

  Future<SingleVideoReadResult> readSingleVideo(
    String bvid, {
    int part = 1,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final notes = <String>[];
    final errors = <ContentSearchError>[];
    final scheduler = FetchScheduler(
      maxConcurrency: 1,
      requestBudget: 20,
      minApiInterval: minApiInterval,
      jitterMax: jitterMax,
      backoffDelays: backoffDelays,
      delay: delay,
      nextInt: nextInt,
      onRefreshWbiKeys: onRefreshWbiKeys,
    );

    var meta = cache.getMeta(bvid);
    if (meta == null) {
      final metaRes = await scheduler.executeApi(
        () => api.fetchVideoMeta(
          bvid: bvid,
          nowMs: _nowMs,
          accountSelection: accountSelection,
        ),
      );
      if (metaRes.isOk && metaRes.data != null) {
        meta = metaRes.data!;
        await cache.putMeta(meta);
      } else {
        return SingleVideoReadResult(
          meta: null,
          notes: notes,
          error: metaRes.message ?? '获取视频详情失败',
        );
      }
    }

    if (meta.pages.isEmpty) {
      return SingleVideoReadResult(
        meta: meta,
        notes: const ['未找到分 P 信息'],
      );
    }
    final pageMeta = meta.pages.firstWhere(
      (p) => p.page == part,
      orElse: () => meta!.pages.first,
    );

    final res = await _fetchPartContent(
      bvid: meta.bvid,
      aid: meta.aid,
      upMid: meta.upMid,
      pageMeta: pageMeta,
      needSubtitle: true,
      needSummary: true,
      summaryFallbackOnly: false,
      accountSelection: accountSelection,
      scheduler: scheduler,
      errors: errors,
      notes: notes,
    );

    return SingleVideoReadResult(
      meta: meta,
      content: res.content,
      notes: notes,
      error: errors.isNotEmpty ? errors.first.message : null,
    );
  }

  ContentSearchReport _searchCacheOnly(
    ContentSearchOptions options,
    String matchPattern,
    Stopwatch stopwatch,
    void Function(ContentSearchProgress progress)? onProgress,
  ) {
    ContentSearchReport emptyWithError(String message) => ContentSearchReport(
      query: options.query,
      matchPattern: matchPattern,
      isRegex: options.isRegex,
      cacheOnly: true,
      candidatesCount: 0,
      fetchedCount: 0,
      cacheHits: 0,
      cacheMisses: 0,
      networkRequests: 0,
      results: const [],
      candidatePool: const [],
      errors: [ContentSearchError(stage: 'pool', message: message)],
      durationMs: stopwatch.elapsedMilliseconds,
    );

    final bundles = cache.loadAllValidCachedVideos();
    Set<String>? filterBvids;
    int? filterUpMid;
    switch (options.scope) {
      case .all:
        break;
      case .up:
        filterUpMid = ScopeTargetParser.parseUpMid(options.scopeTarget);
        if (filterUpMid == null) {
          return emptyWithError('请输入有效的 UP 主 UID 或空间链接');
        }
      case .bvids:
        final parsed = ScopeTargetParser.parseBvids(options.scopeTarget);
        if (parsed.isEmpty) {
          return emptyWithError('未识别到有效的 BV 号');
        }
        filterBvids = parsed.toSet();
      case .fav:
      case .toview:
      case .history:
      case .season:
        return emptyWithError(
          '仅缓存模式暂不支持按「${options.scope.label}」筛选，请切换为「全部本机缓存」「UP主」或「指定BV」',
        );
    }

    final filtered = bundles.where((b) {
      if (filterBvids != null && !filterBvids.contains(b.meta.bvid)) {
        return false;
      }
      if (filterUpMid != null && b.meta.upMid != filterUpMid) {
        return false;
      }
      if (options.sinceTimestampSec != null &&
          b.meta.pubdate > 0 &&
          b.meta.pubdate < options.sinceTimestampSec!) {
        return false;
      }
      return true;
    }).toList();

    final pool = <ContentSearchCandidate>[];
    final results = <VideoSearchResult>[];

    for (var i = 0; i < filtered.length; i++) {
      final bundle = filtered[i];
      final candidate = ContentSearchCandidate(
        bvid: bundle.meta.bvid,
        aid: bundle.meta.aid,
        cid: bundle.meta.pages.firstOrNull?.cid,
        title: bundle.meta.title,
        upName: bundle.meta.upName,
        upMid: bundle.meta.upMid,
        cover: bundle.meta.cover,
        pubdate: bundle.meta.pubdate,
        duration: bundle.meta.duration,
        play: bundle.meta.play,
        desc: bundle.meta.desc,
      );
      pool.add(candidate);

      final hits = ContentMatcher.matchVideo(
        pattern: matchPattern,
        isRegex: options.isRegex,
        enabledSources: options.sources,
        candidate: candidate,
        meta: bundle.meta,
        contents: bundle.contents,
        summaryFallbackOnly: options.summaryFallbackOnly,
        maxHits: options.maxHitsPerVideo,
      );
      if (hits.isNotEmpty) {
        results.add(
          VideoSearchResult(
            candidate: candidate,
            meta: bundle.meta,
            hits: hits,
            fromCache: true,
          ),
        );
      }
    }

    onProgress?.call(
      ContentSearchProgress(
        stage: '本地缓存检索完成',
        processed: filtered.length,
        total: filtered.length,
        hitVideos: results.length,
        cacheHits: filtered.length,
        networkRequests: 0,
      ),
    );

    return ContentSearchReport(
      query: options.query,
      matchPattern: matchPattern,
      isRegex: options.isRegex,
      cacheOnly: true,
      candidatesCount: pool.length,
      fetchedCount: 0,
      cacheHits: pool.length,
      cacheMisses: 0,
      networkRequests: 0,
      results: results,
      candidatePool: pool,
      errors: const [],
      durationMs: stopwatch.elapsedMilliseconds,
    );
  }

  Future<List<ContentSearchCandidate>> _collectCandidates(
    ContentSearchOptions options,
    FetchScheduler scheduler,
    List<ContentSearchError> errors,
  ) async {
    final seen = <String>{};
    final collected = <ContentSearchCandidate>[];

    void addBatch(List<ContentSearchCandidate> items) {
      for (final item in items) {
        if (item.bvid.isEmpty || !seen.add(item.bvid)) continue;
        if (options.sinceTimestampSec != null &&
            item.pubdate > 0 &&
            item.pubdate < options.sinceTimestampSec!) {
          continue;
        }
        collected.add(item);
        if (collected.length >= options.candidateLimit) break;
      }
    }

    if (options.scope == .bvids) {
      final bvids = ScopeTargetParser.parseBvids(options.scopeTarget);
      if (bvids.isEmpty) {
        errors.add(
          const ContentSearchError(
            stage: 'pool',
            message: '未识别到有效的 BV 号',
          ),
        );
        return const [];
      }
      addBatch(bvids.map((b) => ContentSearchCandidate(bvid: b)).toList());
      return collected;
    }

    final maxPages = math.max(1, math.min(options.maxPages, 5));
    int? histMaxOid;
    int? histViewAt;

    for (var page = 1; page <= maxPages; page++) {
      if (scheduler.shouldStop || collected.length >= options.candidateLimit) {
        break;
      }

      ScheduledApiResponse<CandidatePageResult> res;
      switch (options.scope) {
        case .all:
          res = await scheduler.executeApi(
            () => api.searchAll(
              keyword: options.query,
              page: page,
              order: options.order,
              duration: options.duration,
              accountSelection: options.accountSelection,
            ),
          );
        case .up:
          final mid = ScopeTargetParser.parseUpMid(options.scopeTarget);
          if (mid == null) {
            errors.add(
              const ContentSearchError(
                stage: 'pool',
                message: '请输入有效的 UP 主 UID 或空间链接',
              ),
            );
            return const [];
          }
          res = await scheduler.executeApi(
            () => api.searchUp(
              mid: mid,
              keyword: '',
              page: page,
              order: options.order,
              accountSelection: options.accountSelection,
            ),
          );
        case .fav:
          final mediaId = ScopeTargetParser.parseFavMediaId(options.scopeTarget);
          if (mediaId == null) {
            errors.add(
              const ContentSearchError(
                stage: 'pool',
                message: '请选择或输入有效的收藏夹 ID / 链接',
              ),
            );
            return const [];
          }
          res = await scheduler.executeApi(
            () => api.listFavFolder(
              mediaId: mediaId,
              keyword: '',
              page: page,
              accountSelection: options.accountSelection,
            ),
            requiresLogin: true,
          );
        case .toview:
          if (options.accountSelection.mode == .anonymous) {
            errors.add(
              const ContentSearchError(
                stage: 'pool',
                message: '匿名模式无法读取稍后再看，请在右上角设置中切换登录账号',
              ),
            );
            return const [];
          }
          res = await scheduler.executeApi(
            () => api.listWatchLater(
              keyword: '',
              page: page,
              accountSelection: options.accountSelection,
            ),
            requiresLogin: true,
          );
        case .history:
          if (options.accountSelection.mode == .anonymous) {
            errors.add(
              const ContentSearchError(
                stage: 'pool',
                message: '匿名模式无法读取观看历史，请在右上角设置中切换登录账号',
              ),
            );
            return const [];
          }
          res = await scheduler.executeApi(
            () => api.listHistory(
              maxOid: histMaxOid,
              viewAt: histViewAt,
              accountSelection: options.accountSelection,
            ),
            requiresLogin: true,
          );
        case .season:
          final target = ScopeTargetParser.parseSeasonTarget(
            options.scopeTarget,
          );
          if (target == null || target.id == null) {
            errors.add(
              const ContentSearchError(
                stage: 'pool',
                message: '请输入有效的合集 ID 或空间合集链接',
              ),
            );
            return const [];
          }
          res = await scheduler.executeApi(
            () => api.listSeason(
              mid: target.mid,
              id: target.id!,
              isSeries: target.isSeries,
              page: page,
              accountSelection: options.accountSelection,
            ),
          );
        case .bvids:
          return collected;
      }

      if (!res.isOk || res.data == null) {
        errors.add(
          ContentSearchError(
            stage: 'pool',
            code: res.code,
            message: res.message ?? '拉取候选视频列表失败',
          ),
        );
        break;
      }

      addBatch(res.data!.items);
      histMaxOid = res.data!.nextMaxOid;
      histViewAt = res.data!.nextViewAt;
      if (!res.data!.hasMore) break;
    }

    return collected;
  }

  Future<({CachedVideoContent? content, bool usedCache, bool didNetwork})>
  _fetchPartContent({
    required String bvid,
    int? aid,
    int? upMid,
    required VideoPageMeta pageMeta,
    required bool needSubtitle,
    required bool needSummary,
    required bool summaryFallbackOnly,
    required ContentFetchAccountSelection accountSelection,
    required FetchScheduler scheduler,
    required List<ContentSearchError> errors,
    required List<String> notes,
  }) async {
    var content = cache.getContent(bvid, pageMeta.cid);
    var usedCache = false;
    var didNetwork = false;

    final hasSub = cache.hasFreshSubtitle(content);
    final negSub = cache.hasNegativeSubtitle(content);
    final hasSum = cache.hasFreshSummary(content);
    final negSum = cache.hasNegativeSummary(content);

    // Subtitle fetch (playInfo -> DmGrpc fallback -> CDN json download).
    if (needSubtitle && (hasSub || negSub)) {
      usedCache = true;
    } else if (needSubtitle && !scheduler.shouldStop && !scheduler.loginExpired) {
      didNetwork = true;
      final trackRes = await scheduler.executeApi(
        () => api.fetchSubtitleTracks(
          bvid: bvid,
          aid: aid,
          cid: pageMeta.cid,
          accountSelection: accountSelection,
        ),
        requiresLogin: true,
      );
      if (trackRes.isOk && trackRes.data != null) {
        final chosen = selectPreferredSubtitleTrack(trackRes.data!.tracks);
        if (chosen != null && (chosen.subtitleUrl?.isNotEmpty ?? false)) {
          final cuesRes = await scheduler.executeApi(
            () => api.downloadSubtitleJson(subtitleUrl: chosen.subtitleUrl!),
            isCdn: true,
          );
          if (cuesRes.isOk && cuesRes.data != null && cuesRes.data!.isNotEmpty) {
            content = await cache.mergeContent(
              bvid: bvid,
              cid: pageMeta.cid,
              part: pageMeta.page,
              updater: (cur) => cur.copyWith(
                part: pageMeta.page,
                subtitleCues: cuesRes.data!,
                subtitleLan: chosen.lan,
                subtitleVia: trackRes.data!.via,
                subtitleFetchedAtMs: _nowMs,
                clearSubtitleMissing: true,
              ),
            );
          } else if (cuesRes.isOk) {
            content = await cache.mergeContent(
              bvid: bvid,
              cid: pageMeta.cid,
              part: pageMeta.page,
              updater: (cur) => cur.copyWith(
                part: pageMeta.page,
                clearSubtitleData: true,
                subtitleMissingAtMs: _nowMs,
              ),
            );
          } else {
            errors.add(
              ContentSearchError(
                bvid: bvid,
                stage: 'subtitle_cdn',
                code: cuesRes.code,
                message: cuesRes.message ?? '字幕正文下载失败',
              ),
            );
          }
        } else {
          // No subtitle track; record 24h negative cache (may be promoted by AI conclusion fallback).
          content = await cache.mergeContent(
            bvid: bvid,
            cid: pageMeta.cid,
            part: pageMeta.page,
            updater: (cur) => cur.copyWith(
              part: pageMeta.page,
              clearSubtitleData: true,
              subtitleMissingAtMs: _nowMs,
            ),
          );
        }
      } else {
        if (trackRes.failureKind == .unauthorized) {
          notes.add('抓取账号未登录或登录失效，无法获取字幕轨');
        }
        errors.add(
          ContentSearchError(
            bvid: bvid,
            stage: 'subtitle',
            code: trackRes.code,
            message: trackRes.message ?? '获取字幕列表失败',
          ),
        );
      }
    }

    final hasUsableSubtitleNow =
        (content?.subtitleCues?.isNotEmpty ?? false) &&
        cache.hasFreshSubtitle(content);
    final skipSummary = summaryFallbackOnly && hasUsableSubtitleNow;

    // AI conclusion fetch with BiliPai-inspired status diagnosis & fallback cues.
    if (needSummary && !skipSummary) {
      if (hasSum || negSum) {
        usedCache = true;
      } else if (!scheduler.shouldStop && !scheduler.loginExpired) {
        didNetwork = true;
        var sumRes = await scheduler.executeApi(
          () => api.fetchAiConclusion(
            bvid: bvid,
            cid: pageMeta.cid,
            upMid: upMid,
            accountSelection: accountSelection,
          ),
          requiresLogin: true,
        );
        // Retry once if Bilibili reports summary generation is queued.
        if (sumRes.isOk &&
            sumRes.data?.status == .queued &&
            !scheduler.shouldStop) {
          await (delay ?? Future<void>.delayed)(queuedSummaryRetryDelay);
          sumRes = await scheduler.executeApi(
            () => api.fetchAiConclusion(
              bvid: bvid,
              cid: pageMeta.cid,
              upMid: upMid,
              accountSelection: accountSelection,
            ),
            requiresLogin: true,
          );
        }

        if (sumRes.isOk && sumRes.data != null) {
          final parsed = sumRes.data!;
          if (parsed.status == .available) {
            content = await cache.mergeContent(
              bvid: bvid,
              cid: pageMeta.cid,
              part: pageMeta.page,
              updater: (cur) {
                var next = cur.copyWith(
                  part: pageMeta.page,
                  summary: parsed.summary,
                  outlines: parsed.outlines,
                  summaryFetchedAtMs: _nowMs,
                  clearSummaryMissing: true,
                );
                // Promote conclusion fallback subtitle when no track subtitle exists.
                if ((next.subtitleCues?.isEmpty ?? true) &&
                    parsed.fallbackCues.isNotEmpty) {
                  next = next.copyWith(
                    subtitleCues: parsed.fallbackCues,
                    subtitleLan: 'ai-zh',
                    subtitleVia: 'conclusion',
                    subtitleFetchedAtMs: _nowMs,
                    clearSubtitleMissing: true,
                  );
                }
                return next;
              },
            );
          } else if (parsed.status == .noSpeech ||
              parsed.status == .unsupported ||
              parsed.status == .noSummary) {
            content = await cache.mergeContent(
              bvid: bvid,
              cid: pageMeta.cid,
              part: pageMeta.page,
              updater: (cur) => cur.copyWith(
                part: pageMeta.page,
                clearSummaryData: true,
                summaryMissingAtMs: _nowMs,
              ),
            );
          } else if (parsed.status == .queued) {
            notes.add('AI 总结仍在排队生成，稍后可重试');
          }
        } else {
          if (sumRes.failureKind == .unauthorized) {
            notes.add('抓取账号未登录或登录失效，无法获取 AI 总结');
          }
          errors.add(
            ContentSearchError(
              bvid: bvid,
              stage: 'summary',
              code: sumRes.code,
              message: sumRes.message ?? '获取 AI 总结失败',
            ),
          );
        }
      }
    }

    return (
      content: content,
      usedCache: usedCache,
      didNetwork: didNetwork,
    );
  }
}
