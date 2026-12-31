import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';

enum ContentSearchStopReason {
  riskControlCircuitBreaker('已触发风控熔断，已保留已完成结果'),
  budgetExhausted('已达到单次请求预算上限，已保留已完成结果'),
  loginExpired('抓取账号登录态失效，已降级/停止登录态数据源'),
  cancelled('搜索已手动停止，已保留已完成结果');

  const ContentSearchStopReason(this.label);
  final String label;
}

class HighlightSegment {
  const HighlightSegment({
    required this.text,
    required this.isMatch,
  });

  final String text;
  final bool isMatch;
}

class ContentHit {
  const ContentHit({
    required this.source,
    required this.part,
    required this.cid,
    this.fromSec,
    this.toSec,
    required this.content,
    this.context,
    this.via,
    this.matchedKeywords = const [],
  });

  final ContentSource source;
  final int part;
  final int cid;
  final double? fromSec;
  final double? toSec;
  final String content;
  final String? context;
  final String? via;
  final List<String> matchedKeywords;

  int? get progressMs => fromSec != null ? (fromSec! * 1000).round() : null;
}

class VideoSearchResult {
  const VideoSearchResult({
    required this.candidate,
    this.meta,
    required this.hits,
    this.notes = const [],
    this.fromCache = false,
  });

  final ContentSearchCandidate candidate;
  final CachedVideoMeta? meta;
  final List<ContentHit> hits;
  final List<String> notes;
  final bool fromCache;

  String get bvid => meta?.bvid ?? candidate.bvid;
  String get title => (meta?.title.isNotEmpty ?? false)
      ? meta!.title
      : candidate.title;
  String get upName => (meta?.upName.isNotEmpty ?? false)
      ? meta!.upName
      : candidate.upName;
  String get cover => (meta?.cover.isNotEmpty ?? false)
      ? meta!.cover
      : candidate.cover;
  int get play => (meta?.play ?? 0) > 0 ? meta!.play : candidate.play;
  int get pubdate => (meta?.pubdate ?? 0) > 0
      ? meta!.pubdate
      : candidate.pubdate;
  int get duration => (meta?.duration ?? 0) > 0
      ? meta!.duration
      : candidate.duration;
  int? get aid => meta?.aid ?? candidate.aid;
}

class ContentSearchError {
  const ContentSearchError({
    this.bvid,
    required this.stage,
    this.code,
    required this.message,
  });

  final String? bvid;
  final String stage;
  final int? code;
  final String message;
}

class ContentSearchProgress {
  const ContentSearchProgress({
    required this.stage,
    required this.processed,
    required this.total,
    required this.hitVideos,
    required this.cacheHits,
    required this.networkRequests,
    this.currentTitle = '',
  });

  final String stage;
  final int processed;
  final int total;
  final int hitVideos;
  final int cacheHits;
  final int networkRequests;
  final String currentTitle;
}

class ContentSearchReport {
  const ContentSearchReport({
    required this.query,
    required this.matchPattern,
    required this.isRegex,
    required this.cacheOnly,
    required this.candidatesCount,
    required this.fetchedCount,
    required this.cacheHits,
    required this.cacheMisses,
    required this.networkRequests,
    required this.results,
    required this.candidatePool,
    required this.errors,
    this.stoppedReason,
    required this.durationMs,
  });

  final String query;
  final String matchPattern;
  final bool isRegex;
  final bool cacheOnly;
  final int candidatesCount;
  final int fetchedCount;
  final int cacheHits;
  final int cacheMisses;
  final int networkRequests;
  final List<VideoSearchResult> results;
  final List<ContentSearchCandidate> candidatePool;
  final List<ContentSearchError> errors;
  final ContentSearchStopReason? stoppedReason;
  final int durationMs;
}
