import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';

class SubtitleCue {
  const SubtitleCue({
    required this.from,
    required this.to,
    required this.content,
  });

  final double from;
  final double to;
  final String content;

  Map<String, dynamic> toJson() => {
    'from': from,
    'to': to,
    'content': content,
  };

  factory SubtitleCue.fromJson(Map<String, dynamic> json) => SubtitleCue(
    from: (json['from'] as num?)?.toDouble() ?? 0,
    to: (json['to'] as num?)?.toDouble() ?? 0,
    content: json['content'] as String? ?? '',
  );
}

class OutlinePart {
  const OutlinePart({
    required this.timestamp,
    required this.content,
  });

  final int timestamp;
  final String content;

  Map<String, dynamic> toJson() => {
    'timestamp': timestamp,
    'content': content,
  };

  factory OutlinePart.fromJson(Map<String, dynamic> json) => OutlinePart(
    timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
    content: json['content'] as String? ?? '',
  );
}

class OutlineSection {
  const OutlineSection({
    required this.title,
    this.parts = const [],
  });

  final String title;
  final List<OutlinePart> parts;

  Map<String, dynamic> toJson() => {
    'title': title,
    'parts': parts.map((e) => e.toJson()).toList(),
  };

  factory OutlineSection.fromJson(Map<String, dynamic> json) => OutlineSection(
    title: json['title'] as String? ?? '',
    parts: (json['parts'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(OutlinePart.fromJson)
            .toList() ??
        const [],
  );
}

class VideoPageMeta {
  const VideoPageMeta({
    required this.page,
    required this.cid,
    this.part = '',
    this.duration = 0,
    this.width,
    this.height,
  });

  final int page;
  final int cid;
  final String part;
  final int duration;
  final int? width;
  final int? height;

  Dimension? toDimension() {
    if (width != null && height != null && width! > 0 && height! > 0) {
      return Dimension(width: width!, height: height!);
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'page': page,
    'cid': cid,
    'part': part,
    'duration': duration,
    'width': ?width,
    'height': ?height,
  };

  factory VideoPageMeta.fromJson(Map<String, dynamic> json) => VideoPageMeta(
    page: (json['page'] as num?)?.toInt() ?? 1,
    cid: (json['cid'] as num?)?.toInt() ?? 0,
    part: json['part'] as String? ?? '',
    duration: (json['duration'] as num?)?.toInt() ?? 0,
    width: (json['width'] as num?)?.toInt(),
    height: (json['height'] as num?)?.toInt(),
  );
}

class CachedVideoMeta {
  const CachedVideoMeta({
    required this.bvid,
    this.aid,
    required this.title,
    this.desc = '',
    this.upName = '',
    this.upMid,
    this.cover = '',
    this.pubdate = 0,
    this.duration = 0,
    this.play = 0,
    this.pages = const [],
    this.tags = const [],
    this.tagsFetched = false,
    required this.fetchedAtMs,
  });

  final String bvid;
  final int? aid;
  final String title;
  final String desc;
  final String upName;
  final int? upMid;
  final String cover;
  final int pubdate;
  final int duration;
  final int play;
  final List<VideoPageMeta> pages;
  final List<String> tags;
  final bool tagsFetched;
  final int fetchedAtMs;

  Dimension? toDimension([int? cid]) {
    if (cid != null) {
      for (final p in pages) {
        if (p.cid == cid) {
          return p.toDimension();
        }
      }
    }
    return pages.firstOrNull?.toDimension();
  }

  CachedVideoMeta copyWith({
    String? bvid,
    int? aid,
    String? title,
    String? desc,
    String? upName,
    int? upMid,
    String? cover,
    int? pubdate,
    int? duration,
    int? play,
    List<VideoPageMeta>? pages,
    List<String>? tags,
    bool? tagsFetched,
    int? fetchedAtMs,
  }) {
    return CachedVideoMeta(
      bvid: bvid ?? this.bvid,
      aid: aid ?? this.aid,
      title: title ?? this.title,
      desc: desc ?? this.desc,
      upName: upName ?? this.upName,
      upMid: upMid ?? this.upMid,
      cover: cover ?? this.cover,
      pubdate: pubdate ?? this.pubdate,
      duration: duration ?? this.duration,
      play: play ?? this.play,
      pages: pages ?? this.pages,
      tags: tags ?? this.tags,
      tagsFetched: tagsFetched ?? this.tagsFetched,
      fetchedAtMs: fetchedAtMs ?? this.fetchedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'bvid': bvid,
    'aid': ?aid,
    'title': title,
    'desc': desc,
    'upName': upName,
    'upMid': ?upMid,
    'cover': cover,
    'pubdate': pubdate,
    'duration': duration,
    'play': play,
    'pages': pages.map((e) => e.toJson()).toList(),
    'tags': tags,
    'tagsFetched': tagsFetched,
    'fetchedAtMs': fetchedAtMs,
  };

  factory CachedVideoMeta.fromJson(Map<String, dynamic> json) =>
      CachedVideoMeta(
        bvid: json['bvid'] as String? ?? '',
        aid: (json['aid'] as num?)?.toInt(),
        title: json['title'] as String? ?? '',
        desc: json['desc'] as String? ?? '',
        upName: json['upName'] as String? ?? '',
        upMid: (json['upMid'] as num?)?.toInt(),
        cover: json['cover'] as String? ?? '',
        pubdate: (json['pubdate'] as num?)?.toInt() ?? 0,
        duration: (json['duration'] as num?)?.toInt() ?? 0,
        play: (json['play'] as num?)?.toInt() ?? 0,
        pages: (json['pages'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(VideoPageMeta.fromJson)
                .toList() ??
            const [],
        tags: (json['tags'] as List<dynamic>?)
                ?.whereType<String>()
                .toList() ??
            const [],
        tagsFetched: json['tagsFetched'] as bool? ?? false,
        fetchedAtMs: (json['fetchedAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// Cached content payload for a single `(bvid, cid)` video part.
/// Short-lived signed `subtitleUrl` values are intentionally never stored.
class CachedVideoContent {
  const CachedVideoContent({
    required this.bvid,
    required this.cid,
    this.part = 1,
    this.subtitleCues,
    this.subtitleLan,
    this.subtitleVia,
    this.subtitleFetchedAtMs,
    this.subtitleMissingAtMs,
    this.summary,
    this.outlines,
    this.summaryFetchedAtMs,
    this.summaryMissingAtMs,
    required this.updatedAtMs,
  });

  final String bvid;
  final int cid;
  final int part;
  final List<SubtitleCue>? subtitleCues;
  final String? subtitleLan;

  /// One of `'track'`, `'dm_grpc'`, or `'conclusion'`.
  final String? subtitleVia;
  final int? subtitleFetchedAtMs;
  final int? subtitleMissingAtMs;

  final String? summary;
  final List<OutlineSection>? outlines;
  final int? summaryFetchedAtMs;
  final int? summaryMissingAtMs;

  final int updatedAtMs;

  CachedVideoContent copyWith({
    String? bvid,
    int? cid,
    int? part,
    List<SubtitleCue>? subtitleCues,
    String? subtitleLan,
    String? subtitleVia,
    int? subtitleFetchedAtMs,
    int? subtitleMissingAtMs,
    bool clearSubtitleData = false,
    bool clearSubtitleMissing = false,
    String? summary,
    List<OutlineSection>? outlines,
    int? summaryFetchedAtMs,
    int? summaryMissingAtMs,
    bool clearSummaryData = false,
    bool clearSummaryMissing = false,
    int? updatedAtMs,
  }) {
    return CachedVideoContent(
      bvid: bvid ?? this.bvid,
      cid: cid ?? this.cid,
      part: part ?? this.part,
      subtitleCues: clearSubtitleData
          ? null
          : (subtitleCues ?? this.subtitleCues),
      subtitleLan: clearSubtitleData
          ? null
          : (subtitleLan ?? this.subtitleLan),
      subtitleVia: clearSubtitleData
          ? null
          : (subtitleVia ?? this.subtitleVia),
      subtitleFetchedAtMs: clearSubtitleData
          ? null
          : (subtitleFetchedAtMs ?? this.subtitleFetchedAtMs),
      subtitleMissingAtMs: clearSubtitleMissing
          ? null
          : (subtitleMissingAtMs ?? this.subtitleMissingAtMs),
      summary: clearSummaryData ? null : (summary ?? this.summary),
      outlines: clearSummaryData ? null : (outlines ?? this.outlines),
      summaryFetchedAtMs: clearSummaryData
          ? null
          : (summaryFetchedAtMs ?? this.summaryFetchedAtMs),
      summaryMissingAtMs: clearSummaryMissing
          ? null
          : (summaryMissingAtMs ?? this.summaryMissingAtMs),
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'bvid': bvid,
    'cid': cid,
    'part': part,
    if (subtitleCues != null)
      'subtitleCues': subtitleCues!.map((e) => e.toJson()).toList(),
    'subtitleLan': ?subtitleLan,
    'subtitleVia': ?subtitleVia,
    'subtitleFetchedAtMs': ?subtitleFetchedAtMs,
    'subtitleMissingAtMs': ?subtitleMissingAtMs,
    'summary': ?summary,
    if (outlines != null) 'outlines': outlines!.map((e) => e.toJson()).toList(),
    'summaryFetchedAtMs': ?summaryFetchedAtMs,
    'summaryMissingAtMs': ?summaryMissingAtMs,
    'updatedAtMs': updatedAtMs,
  };

  factory CachedVideoContent.fromJson(Map<String, dynamic> json) =>
      CachedVideoContent(
        bvid: json['bvid'] as String? ?? '',
        cid: (json['cid'] as num?)?.toInt() ?? 0,
        part: (json['part'] as num?)?.toInt() ?? 1,
        subtitleCues: (json['subtitleCues'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(SubtitleCue.fromJson)
            .toList(),
        subtitleLan: json['subtitleLan'] as String?,
        subtitleVia: json['subtitleVia'] as String?,
        subtitleFetchedAtMs: (json['subtitleFetchedAtMs'] as num?)?.toInt(),
        subtitleMissingAtMs: (json['subtitleMissingAtMs'] as num?)?.toInt(),
        summary: json['summary'] as String?,
        outlines: (json['outlines'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(OutlineSection.fromJson)
            .toList(),
        summaryFetchedAtMs: (json['summaryFetchedAtMs'] as num?)?.toInt(),
        summaryMissingAtMs: (json['summaryMissingAtMs'] as num?)?.toInt(),
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}
