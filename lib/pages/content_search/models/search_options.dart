import 'package:PiliPlus/models/common/search/video_search_type.dart';

enum ContentSearchScope {
  all('全站'),
  up('UP主'),
  fav('收藏夹'),
  toview('稍后再看'),
  history('观看历史'),
  season('合集'),
  bvids('指定BV');

  const ContentSearchScope(this.label);
  final String label;

  bool get needsTarget => switch (this) {
    .up || .fav || .season || .bvids => true,
    .all || .toview || .history => false,
  };

  bool get supportsQueryRecall => switch (this) {
    .all || .up || .fav || .toview => true,
    .history || .season || .bvids => false,
  };
}

enum ContentSource {
  subtitle('字幕'),
  summary('AI总结'),
  desc('简介'),
  tag('标签');

  const ContentSource(this.label);
  final String label;

  static const Set<ContentSource> all = {subtitle, summary, desc, tag};
}

enum ContentFetchAccountMode { main, specific, anonymous }

class ContentFetchAccountSelection {
  const ContentFetchAccountSelection({
    required this.mode,
    this.mid,
  });

  const ContentFetchAccountSelection.main()
    : mode = .main,
      mid = null;

  const ContentFetchAccountSelection.anonymous()
    : mode = .anonymous,
      mid = null;

  const ContentFetchAccountSelection.specific(int this.mid)
    : mode = .specific;

  final ContentFetchAccountMode mode;
  final int? mid;

  String toStorageValue() => switch (mode) {
    .main => 'main',
    .anonymous => 'anonymous',
    .specific => mid != null && mid! > 0 ? 'mid:$mid' : 'main',
  };

  factory ContentFetchAccountSelection.fromStorageValue(String? raw) {
    final value = raw?.trim() ?? '';
    if (value == 'anonymous') {
      return const .anonymous();
    }
    if (value.startsWith('mid:')) {
      final parsed = int.tryParse(value.substring(4));
      if (parsed != null && parsed > 0) {
        return .specific(parsed);
      }
    }
    return const .main();
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ContentFetchAccountSelection &&
            other.mode == mode &&
            other.mid == mid);
  }

  @override
  int get hashCode => Object.hash(mode, mid);
}

class ContentSearchOptions {
  const ContentSearchOptions({
    required this.query,
    this.matchPattern,
    this.scope = .all,
    this.scopeTarget = '',
    this.sources = ContentSource.all,
    this.isRegex = false,
    this.cacheOnly = false,
    this.includeAllParts = false,
    this.maxPartsBudget = 40,
    this.candidateLimit = 20,
    this.maxPages = 2,
    this.concurrency = 3,
    this.requestBudget = 150,
    this.order = .totalrank,
    this.duration = .all,
    this.sinceTimestampSec,
    this.summaryFallbackOnly = false,
    this.maxHitsPerVideo = 20,
    this.accountSelection = const .main(),
  });

  final String query;
  final String? matchPattern;
  final ContentSearchScope scope;
  final String scopeTarget;
  final Set<ContentSource> sources;
  final bool isRegex;
  final bool cacheOnly;
  final bool includeAllParts;
  final int maxPartsBudget;
  final int candidateLimit;
  final int maxPages;
  final int concurrency;
  final int requestBudget;
  final ArchiveFilterType order;
  final VideoDurationType duration;
  final int? sinceTimestampSec;
  final bool summaryFallbackOnly;
  final int maxHitsPerVideo;
  final ContentFetchAccountSelection accountSelection;

  int get effectiveConcurrency => concurrency.clamp(1, 5);

  String get effectiveMatchPattern {
    final override = matchPattern?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }
    return query.trim();
  }

  ContentSearchOptions copyWith({
    String? query,
    String? matchPattern,
    bool clearMatchPattern = false,
    ContentSearchScope? scope,
    String? scopeTarget,
    Set<ContentSource>? sources,
    bool? isRegex,
    bool? cacheOnly,
    bool? includeAllParts,
    int? maxPartsBudget,
    int? candidateLimit,
    int? maxPages,
    int? concurrency,
    int? requestBudget,
    ArchiveFilterType? order,
    VideoDurationType? duration,
    int? sinceTimestampSec,
    bool clearSince = false,
    bool? summaryFallbackOnly,
    int? maxHitsPerVideo,
    ContentFetchAccountSelection? accountSelection,
  }) {
    return ContentSearchOptions(
      query: query ?? this.query,
      matchPattern: clearMatchPattern
          ? null
          : (matchPattern ?? this.matchPattern),
      scope: scope ?? this.scope,
      scopeTarget: scopeTarget ?? this.scopeTarget,
      sources: sources ?? this.sources,
      isRegex: isRegex ?? this.isRegex,
      cacheOnly: cacheOnly ?? this.cacheOnly,
      includeAllParts: includeAllParts ?? this.includeAllParts,
      maxPartsBudget: maxPartsBudget ?? this.maxPartsBudget,
      candidateLimit: candidateLimit ?? this.candidateLimit,
      maxPages: maxPages ?? this.maxPages,
      concurrency: (concurrency ?? this.concurrency).clamp(1, 5),
      requestBudget: requestBudget ?? this.requestBudget,
      order: order ?? this.order,
      duration: duration ?? this.duration,
      sinceTimestampSec: clearSince
          ? null
          : (sinceTimestampSec ?? this.sinceTimestampSec),
      summaryFallbackOnly: summaryFallbackOnly ?? this.summaryFallbackOnly,
      maxHitsPerVideo: maxHitsPerVideo ?? this.maxHitsPerVideo,
      accountSelection: accountSelection ?? this.accountSelection,
    );
  }
}
