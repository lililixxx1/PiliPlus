import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/member/web_ss_type.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/data.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/data.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/list.dart';
import 'package:PiliPlus/models_new/later/data.dart';
import 'package:PiliPlus/models_new/history/data.dart';
import 'package:PiliPlus/models_new/member/search_archive/data.dart';
import 'package:PiliPlus/models_new/member/season_web/data.dart';
import 'package:PiliPlus/models_new/sub/sub_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_ai_conclusion/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_play_info/data.dart';
import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/models_new/video/video_tag/data.dart';
import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/services/fetch_scheduler.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';

class CandidatePageResult {
  const CandidatePageResult({
    required this.items,
    this.hasMore = false,
    this.nextMaxOid,
    this.nextViewAt,
  });

  final List<ContentSearchCandidate> items;
  final bool hasMore;
  final int? nextMaxOid;
  final int? nextViewAt;
}

class SubtitleFetchResult {
  const SubtitleFetchResult({
    required this.tracks,
    required this.via,
  });

  final List<Subtitle> tracks;
  final String via; // 'track' or 'dm_grpc'
}

enum AiConclusionStatus {
  available,
  queued,
  noSpeech,
  noSummary,
  unsupported,
  unauthorized,
  riskControl,
  retryableFailure,
  failure,
}

class AiConclusionParseResult {
  const AiConclusionParseResult({
    required this.status,
    this.summary,
    this.outlines = const [],
    this.fallbackCues = const [],
    this.code,
    this.stid,
    this.message,
  });

  final AiConclusionStatus status;
  final String? summary;
  final List<OutlineSection> outlines;
  final List<SubtitleCue> fallbackCues;
  final int? code;
  final String? stid;
  final String? message;
}

bool isTrustedBilibiliSubtitleUrl(String rawUrl) {
  final upgraded = rawUrl.trim().http2https;
  if (upgraded.isEmpty) return false;
  final uri = Uri.tryParse(upgraded);
  if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
  if (uri.userInfo.isNotEmpty) return false;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  return host == 'bilibili.com' ||
      host.endsWith('.bilibili.com') ||
      host == 'hdslb.com' ||
      host.endsWith('.hdslb.com');
}

List<SubtitleCue> parseSubtitleBodyJson(dynamic json) {
  if (json is! Map) return const [];
  final body = json['body'];
  if (body is! List) return const [];
  final cues = <SubtitleCue>[];
  for (final item in body) {
    if (item is! Map) continue;
    final content = (item['content'] as String?)?.trim() ?? '';
    if (content.isEmpty) continue;
    final from = (item['from'] as num?)?.toDouble() ?? 0;
    final to = (item['to'] as num?)?.toDouble() ?? from;
    cues.add(SubtitleCue(from: from, to: to, content: content));
  }
  return cues;
}

Subtitle? selectPreferredSubtitleTrack(List<Subtitle> tracks) {
  final usable = tracks
      .where((e) => (e.subtitleUrl?.trim().isNotEmpty ?? false))
      .toList();
  if (usable.isEmpty) return null;

  // 1. Non-AI Chinese track
  for (final t in usable) {
    if (!t.isAi && t.lan.toLowerCase().contains('zh')) return t;
  }
  // 2. Bilibili AI Chinese track
  for (final t in usable) {
    if (t.lan.toLowerCase() == 'ai-zh') return t;
  }
  // 3. Any Chinese track
  for (final t in usable) {
    if (t.lan.toLowerCase().contains('zh')) return t;
  }
  // 4. First usable track
  return usable.first;
}

ApiFailureKind classifyBiliResponse(int? statusCode, dynamic body) {
  if (statusCode == 412) return .riskControl;
  if (statusCode == 408 ||
      statusCode == 425 ||
      statusCode == 429 ||
      (statusCode != null && statusCode >= 500 && statusCode < 600)) {
    return .retryable;
  }
  if (body is! Map) return .retryable;
  final code = body['code'] is int ? body['code'] as int : null;
  if (code == -412 || code == -352) return .riskControl;
  if (code == -101) return .unauthorized;
  if (code == 0) {
    final data = body['data'];
    if (data is Map && data['v_voucher'] != null) {
      return .voucher;
    }
    return .none;
  }
  return .fatal;
}

AiConclusionParseResult parseAiConclusionResponse(
  int? statusCode,
  dynamic body,
) {
  if (statusCode == 412) {
    return const AiConclusionParseResult(
      status: .riskControl,
      code: -412,
      message: 'http_412',
    );
  }
  if (statusCode == 408 ||
      statusCode == 425 ||
      statusCode == 429 ||
      (statusCode != null && statusCode >= 500 && statusCode < 600)) {
    return AiConclusionParseResult(
      status: .retryableFailure,
      code: statusCode,
      message: 'http_$statusCode',
    );
  }
  if (body is! Map) {
    return const AiConclusionParseResult(
      status: .retryableFailure,
      message: 'invalid_response',
    );
  }
  final rootCode = body['code'] is int ? body['code'] as int : null;
  if (rootCode == -412 || rootCode == -352) {
    return AiConclusionParseResult(
      status: .riskControl,
      code: rootCode,
      message: body['message']?.toString(),
    );
  }
  if (rootCode == -101) {
    return AiConclusionParseResult(
      status: .unauthorized,
      code: rootCode,
      message: body['message']?.toString(),
    );
  }
  if (rootCode != 0) {
    return AiConclusionParseResult(
      status: .failure,
      code: rootCode,
      message: body['message']?.toString(),
    );
  }

  final data = body['data'];
  if (data is! Map<String, dynamic>) {
    if (data is Map) {
      return _parseAiConclusionData(Map<String, dynamic>.from(data));
    }
    return const AiConclusionParseResult(status: .noSummary, code: 0);
  }
  return _parseAiConclusionData(data);
}

AiConclusionParseResult _parseAiConclusionData(Map<String, dynamic> data) {
  if (data['v_voucher'] != null) {
    return const AiConclusionParseResult(
      status: .riskControl,
      code: -352,
      message: 'v_voucher',
    );
  }
  final dataCode = data['code'] is int ? data['code'] as int : null;
  final stid = (data['stid']?.toString() ?? '').trim();

  if (dataCode == 1 && stid == '0') {
    return AiConclusionParseResult(
      status: .queued,
      code: dataCode,
      stid: stid,
    );
  }
  if (dataCode == 1 && stid.isEmpty) {
    return AiConclusionParseResult(
      status: .noSpeech,
      code: dataCode,
      stid: stid,
    );
  }
  if (dataCode == -1) {
    return AiConclusionParseResult(
      status: .unsupported,
      code: dataCode,
      stid: stid,
    );
  }
  if (dataCode == 1) {
    return AiConclusionParseResult(
      status: .noSummary,
      code: dataCode,
      stid: stid,
    );
  }
  if (dataCode != 0) {
    return AiConclusionParseResult(
      status: .noSummary,
      code: dataCode,
      stid: stid,
    );
  }

  final parsed = AiConclusionData.fromJson(data);
  final summary = parsed.modelResult?.summary?.trim();
  final outlines = <OutlineSection>[];
  for (final sec in parsed.modelResult?.outline ?? const []) {
    final parts = <OutlinePart>[];
    for (final part in sec.partOutline ?? const []) {
      final content = part.content?.trim() ?? '';
      if (content.isEmpty) continue;
      parts.add(
        OutlinePart(
          timestamp: part.timestamp ?? 0,
          content: content,
        ),
      );
    }
    final title = sec.title?.trim() ?? '';
    if (title.isNotEmpty || parts.isNotEmpty) {
      outlines.add(OutlineSection(title: title, parts: parts));
    }
  }

  // Extract Bilibili's conclusion fallback subtitle cues (model_result.subtitle).
  final fallbackCues = <SubtitleCue>[];
  final modelResult = data['model_result'];
  if (modelResult is Map && modelResult['subtitle'] is List) {
    for (final group in modelResult['subtitle'] as List) {
      if (group is! Map) continue;
      final partSub = group['part_subtitle'];
      if (partSub is! List) continue;
      for (final seg in partSub) {
        if (seg is! Map) continue;
        final content = (seg['content'] as String?)?.trim() ?? '';
        if (content.isEmpty) continue;
        final start = (seg['start_timestamp'] as num?)?.toDouble() ?? 0;
        final end = (seg['end_timestamp'] as num?)?.toDouble() ?? start;
        fallbackCues.add(SubtitleCue(from: start, to: end, content: content));
      }
    }
  }

  final hasContent =
      (summary?.isNotEmpty ?? false) ||
      outlines.isNotEmpty ||
      fallbackCues.isNotEmpty;
  if (!hasContent) {
    return AiConclusionParseResult(
      status: .noSummary,
      code: dataCode,
      stid: stid,
    );
  }
  return AiConclusionParseResult(
    status: .available,
    summary: (summary?.isNotEmpty ?? false) ? summary : null,
    outlines: outlines,
    fallbackCues: fallbackCues,
    code: dataCode,
    stid: stid,
  );
}

abstract class ContentBiliApi {
  Future<ScheduledApiResponse<CandidatePageResult>> searchAll({
    required String keyword,
    required int page,
    ArchiveFilterType order = .totalrank,
    VideoDurationType duration = .all,
    required ContentFetchAccountSelection accountSelection,
  });

  Future<ScheduledApiResponse<CandidatePageResult>> searchUp({
    required int mid,
    required String keyword,
    required int page,
    ArchiveFilterType order = .pubdate,
    required ContentFetchAccountSelection accountSelection,
  });

  Future<ScheduledApiResponse<CandidatePageResult>> listFavFolder({
    required int mediaId,
    required String keyword,
    required int page,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  });

  Future<ScheduledApiResponse<CandidatePageResult>> listWatchLater({
    required String keyword,
    required int page,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  });

  Future<ScheduledApiResponse<CandidatePageResult>> listHistory({
    int? maxOid,
    int? viewAt,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  });

  Future<ScheduledApiResponse<CandidatePageResult>> listSeason({
    int? mid,
    required int id,
    required bool isSeries,
    required int page,
    required ContentFetchAccountSelection accountSelection,
  });

  Future<ScheduledApiResponse<CachedVideoMeta>> fetchVideoMeta({
    required String bvid,
    required int nowMs,
    required ContentFetchAccountSelection accountSelection,
  });

  Future<ScheduledApiResponse<List<String>>> fetchVideoTags({
    required String bvid,
    required ContentFetchAccountSelection accountSelection,
  });

  Future<ScheduledApiResponse<SubtitleFetchResult>> fetchSubtitleTracks({
    required String bvid,
    int? aid,
    required int cid,
    required ContentFetchAccountSelection accountSelection,
  });

  Future<ScheduledApiResponse<List<SubtitleCue>>> downloadSubtitleJson({
    required String subtitleUrl,
  });

  Future<ScheduledApiResponse<AiConclusionParseResult>> fetchAiConclusion({
    required String bvid,
    required int cid,
    int? upMid,
    required ContentFetchAccountSelection accountSelection,
  });
}

class PiliContentBiliApi implements ContentBiliApi {
  const PiliContentBiliApi();

  static bool _allow412(int? status) =>
      status != null && ((status >= 200 && status < 300) || status == 412);

  static Account resolveFetchAccount(ContentFetchAccountSelection selection) {
    switch (selection.mode) {
      case .anonymous:
        return AnonymousAccount();
      case .specific:
        final targetMid = selection.mid;
        if (targetMid != null && targetMid > 0) {
          for (final acc in Accounts.account.values) {
            if (acc.mid == targetMid) return acc;
          }
        }
        return AnonymousAccount();
      case .main:
        return Accounts.main;
    }
  }

  static Future<List<FavFolderInfo>> fetchFavFolders({
    required ContentFetchAccountSelection accountSelection,
  }) async {
    if (accountSelection.mode == .anonymous) {
      return const [];
    }
    final account = resolveFetchAccount(accountSelection);
    if (!account.isLogin || account.mid <= 0) {
      return const [];
    }
    final res = await Request().get(
      Api.favFolder,
      queryParameters: {'up_mid': account.mid},
      options: Options(
        extra: {'account': account},
        validateStatus: _allow412,
      ),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none || res.data is! Map || res.data['data'] is! Map) {
      return const [];
    }
    try {
      final data = FavFolderData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      return data.list ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> invalidateWbiCache() async {
    await GStorage.localCache.delete(LocalCacheKey.timeStamp);
  }

  Options _opts(
    Account account, {
    Map<String, dynamic>? headers,
  }) {
    return Options(
      extra: {'account': account},
      headers: headers,
      validateStatus: _allow412,
    );
  }

  int? _extractCode(dynamic data) =>
      data is Map && data['code'] is int ? data['code'] as int : null;

  String? _extractMessage(dynamic data) =>
      data is Map ? data['message']?.toString() : null;

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> searchAll({
    required String keyword,
    required int page,
    ArchiveFilterType order = .totalrank,
    VideoDurationType duration = .all,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final account = resolveFetchAccount(accountSelection);
    final params = await WbiSign.makSign({
      'search_type': 'video',
      'keyword': keyword,
      'page': page,
      'order': order.name,
      if (duration != .all) 'duration': duration.index,
      'page_size': 20,
      'platform': 'pc',
      'web_location': 1430654,
    });
    final res = await Request().get(
      Api.searchByType,
      queryParameters: params,
      options: _opts(
        account,
        headers: {
          'origin': 'https://search.bilibili.com',
          'referer':
              'https://search.bilibili.com/video?keyword=${Uri.encodeFull(keyword)}',
          'user-agent': BrowserUa.pc,
        },
      ),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: failure == .voucher ? 'v_voucher' : _extractMessage(res.data),
      );
    }
    try {
      final data = SearchVideoData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final items = (data.list ?? const [])
          .where((e) => e.bvid?.isNotEmpty ?? false)
          .map(
            (e) => ContentSearchCandidate(
              bvid: e.bvid!,
              aid: e.aid,
              title: e.title,
              upName: e.owner.name ?? '',
              upMid: e.owner.mid,
              cover: e.cover ?? '',
              pubdate: e.pubdate ?? 0,
              duration: e.duration > 0 ? e.duration : 0,
              play: e.stat.view ?? 0,
              desc: e.desc ?? '',
            ),
          )
          .toList();
      final total = data.numResults ?? 0;
      return ScheduledApiResponse.ok(
        CandidatePageResult(
          items: items,
          hasMore: items.length >= 20 && page * 20 < total,
        ),
      );
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> searchUp({
    required int mid,
    required String keyword,
    required int page,
    ArchiveFilterType order = .pubdate,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final account = resolveFetchAccount(accountSelection);
    final orderParam = switch (order) {
      .click => 'click',
      .stow => 'stow',
      _ => 'pubdate',
    };
    final params = await WbiSign.makSign({
      'mid': mid,
      'ps': 30,
      'tid': 0,
      'pn': page,
      if (keyword.isNotEmpty) 'keyword': keyword,
      'order': orderParam,
      'platform': 'web',
      'web_location': 333.1387,
      'order_avoided': true,
      'dm_img_list': '[]',
      'dm_img_str': Utils.base64EncodeRandomString(16, 64),
      'dm_cover_img_str': Utils.base64EncodeRandomString(32, 128),
      'dm_img_inter': '{"ds":[],"wh":[0,0,0],"of":[0,0,0]}',
    });
    final res = await Request().get(
      Api.searchArchive,
      queryParameters: params,
      options: _opts(
        account,
        headers: {
          'user-agent': BrowserUa.pc,
          'referer': '${HttpString.spaceBaseUrl}/$mid',
          'origin': HttpString.spaceBaseUrl,
        },
      ),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: failure == .voucher ? 'v_voucher' : _extractMessage(res.data),
      );
    }
    try {
      final data = SearchArchiveData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final vlist = data.list?.vlist ?? const [];
      final items = vlist
          .where((e) => e.bvid?.isNotEmpty ?? false)
          .map(
            (e) => ContentSearchCandidate(
              bvid: e.bvid!,
              aid: e.aid,
              title: e.title,
              upName: e.owner.name ?? '',
              upMid: e.owner.mid ?? mid,
              cover: e.cover ?? '',
              pubdate: e.pubdate ?? 0,
              duration: e.duration > 0 ? e.duration : 0,
              play: e.stat.view ?? 0,
              desc: e.desc ?? '',
            ),
          )
          .toList();
      final total = data.page?.count ?? 0;
      return ScheduledApiResponse.ok(
        CandidatePageResult(
          items: items,
          hasMore: vlist.isNotEmpty && page * 30 < total,
        ),
      );
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listFavFolder({
    required int mediaId,
    required String keyword,
    required int page,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  }) async {
    final account = resolveFetchAccount(accountSelection);
    final res = await Request().get(
      Api.favResourceList,
      queryParameters: {
        'media_id': mediaId,
        'pn': page,
        'ps': 20,
        'keyword': keyword,
        'order': 'mtime',
        'type': 0,
        'tid': 0,
        'platform': 'web',
      },
      options: _opts(account),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: _extractMessage(res.data),
      );
    }
    try {
      final data = FavDetailData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final items = (data.medias ?? const [])
          .where((e) => e.bvid?.isNotEmpty ?? false)
          .map(
            (e) => ContentSearchCandidate(
              bvid: e.bvid!,
              aid: e.id,
              cid: e.ugc?.firstCid,
              title: e.title ?? '',
              upName: e.upper?.name ?? '',
              upMid: e.upper?.mid,
              cover: e.cover ?? '',
              duration: e.duration ?? 0,
              play: e.cntInfo?.play ?? 0,
              desc: e.intro ?? '',
            ),
          )
          .toList();
      return ScheduledApiResponse.ok(
        CandidatePageResult(items: items, hasMore: data.hasMore ?? false),
      );
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listWatchLater({
    required String keyword,
    required int page,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  }) async {
    final account = resolveFetchAccount(accountSelection);
    if (!account.isLogin) {
      return const ScheduledApiResponse.failed(
        failureKind: .unauthorized,
        code: -101,
        message: '所选抓取账号未登录或已失效',
      );
    }
    final params = await WbiSign.makSign({
      'pn': page,
      'ps': 20,
      'viewed': 0,
      'key': keyword,
      'asc': false,
      'need_split': true,
      'web_location': 333.881,
    });
    final res = await Request().get(
      Api.seeYouLater,
      queryParameters: params,
      options: _opts(account),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: _extractMessage(res.data),
      );
    }
    try {
      final data = LaterData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final list = data.list ?? const [];
      final items = list
          .where((e) => e.bvid?.isNotEmpty ?? false)
          .map(
            (e) => ContentSearchCandidate(
              bvid: e.bvid!,
              aid: e.aid,
              cid: e.cid,
              title: e.title ?? '',
              upName: e.owner?.name ?? '',
              upMid: e.owner?.mid,
              cover: e.pic ?? '',
              pubdate: e.pubdate ?? 0,
              duration: e.duration ?? 0,
              play: e.stat?.view ?? 0,
            ),
          )
          .toList();
      final total = data.count ?? 0;
      return ScheduledApiResponse.ok(
        CandidatePageResult(
          items: items,
          hasMore: list.isNotEmpty && page * 20 < total,
        ),
      );
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listHistory({
    int? maxOid,
    int? viewAt,
    ContentFetchAccountSelection accountSelection =
        const ContentFetchAccountSelection.main(),
  }) async {
    final account = resolveFetchAccount(accountSelection);
    if (!account.isLogin) {
      return const ScheduledApiResponse.failed(
        failureKind: .unauthorized,
        code: -101,
        message: '所选抓取账号未登录或已失效',
      );
    }
    final res = await Request().get(
      Api.historyList,
      queryParameters: {
        'type': 'archive',
        'ps': 20,
        'max': maxOid ?? 0,
        'view_at': viewAt ?? 0,
      },
      options: _opts(account),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: _extractMessage(res.data),
      );
    }
    try {
      final data = HistoryData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final list = data.list ?? const [];
      final items = list
          .where(
            (e) =>
                e.history.business == 'archive' &&
                (e.history.bvid?.isNotEmpty ?? false),
          )
          .map(
            (e) => ContentSearchCandidate(
              bvid: e.history.bvid!,
              aid: e.history.oid,
              cid: e.history.cid,
              title: e.title ?? '',
              upName: e.authorName ?? '',
              upMid: e.authorMid,
              cover: e.cover ?? '',
              pubdate: e.viewAt ?? 0,
              duration: e.duration ?? 0,
            ),
          )
          .toList();
      final last = list.lastOrNull;
      return ScheduledApiResponse.ok(
        CandidatePageResult(
          items: items,
          hasMore: list.length >= 20 && last != null,
          nextMaxOid: last?.history.oid,
          nextViewAt: last?.viewAt,
        ),
      );
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<CandidatePageResult>> listSeason({
    int? mid,
    required int id,
    required bool isSeries,
    required int page,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final account = resolveFetchAccount(accountSelection);
    if (mid != null && mid > 0) {
      final type = isSeries ? WebSsType.series : WebSsType.season;
      final res = await Request().get(
        type.api,
        queryParameters: switch (type) {
          .season => {
            'mid': mid,
            'season_id': id,
            'sort_reverse': false,
            'page_size': 30,
            'page_num': page,
            'web_location': 333.1387,
          },
          .series => {
            'mid': mid,
            'series_id': id,
            'sort': 'desc',
            'ps': 30,
            'pn': page,
            'web_location': 333.1387,
          },
        },
        options: _opts(
          account,
          headers: {
            'user-agent': BrowserUa.pc,
            'referer': '${HttpString.spaceBaseUrl}/$mid',
            'origin': HttpString.spaceBaseUrl,
          },
        ),
      );
      final failure = classifyBiliResponse(res.statusCode, res.data);
      if (failure != .none) {
        return ScheduledApiResponse.failed(
          failureKind: failure,
          code: _extractCode(res.data) ?? res.statusCode,
          message: _extractMessage(res.data),
        );
      }
      try {
        final data = SeasonWebData.fromJson(
          Map<String, dynamic>.from(res.data['data'] as Map),
        );
        final archives = data.archives ?? const [];
        final items = archives
            .where((e) => e.bvid?.isNotEmpty ?? false)
            .map(
              (e) => ContentSearchCandidate(
                bvid: e.bvid!,
                aid: e.aid,
                title: e.title,
                upName: e.owner.name ?? '',
                upMid: e.owner.mid ?? mid,
                cover: e.cover ?? '',
                pubdate: e.pubdate ?? 0,
                duration: e.duration > 0 ? e.duration : 0,
                play: e.stat.view ?? 0,
              ),
            )
            .toList();
        final total = data.page?.total ?? 0;
        return ScheduledApiResponse.ok(
          CandidatePageResult(
            items: items,
            hasMore: archives.isNotEmpty && page * 30 < total,
          ),
        );
      } catch (e) {
        return ScheduledApiResponse.failed(
          failureKind: .fatal,
          message: e.toString(),
        );
      }
    }

    // Fallback: season_id without mid uses FavSeasonList endpoint.
    final res = await Request().get(
      Api.favSeasonList,
      queryParameters: {
        'season_id': id,
        'ps': 20,
        'pn': page,
      },
      options: _opts(account),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: _extractMessage(res.data),
      );
    }
    try {
      final data = SubDetailData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final medias = data.medias ?? const [];
      final items = medias
          .where((e) => e.bvid?.isNotEmpty ?? false)
          .map(
            (e) => ContentSearchCandidate(
              bvid: e.bvid!,
              aid: e.id,
              title: e.title ?? '',
              cover: e.cover ?? '',
              pubdate: e.pubtime ?? 0,
              duration: e.duration ?? 0,
              play: e.cntInfo?.play ?? 0,
            ),
          )
          .toList();
      return ScheduledApiResponse.ok(
        CandidatePageResult(items: items, hasMore: medias.length >= 20),
      );
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<CachedVideoMeta>> fetchVideoMeta({
    required String bvid,
    required int nowMs,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final account = resolveFetchAccount(accountSelection);
    final params = await WbiSign.makSign({'bvid': bvid});
    final res = await Request().get(
      Api.videoIntro,
      queryParameters: params,
      options: _opts(account),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: failure == .voucher ? 'v_voucher' : _extractMessage(res.data),
      );
    }
    try {
      final detail = VideoDetailData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final pages = (detail.pages ?? const [])
          .where((p) => (p.cid ?? 0) > 0)
          .map(
            (p) => VideoPageMeta(
              page: p.page ?? 1,
              cid: p.cid!,
              part: p.part ?? '',
              duration: p.duration ?? 0,
              width: p.dimension?.width,
              height: p.dimension?.height,
            ),
          )
          .toList();
      if (pages.isEmpty && (detail.cid ?? 0) > 0) {
        pages.add(
          VideoPageMeta(
            page: 1,
            cid: detail.cid!,
            duration: detail.duration ?? 0,
            width: detail.dimension?.width,
            height: detail.dimension?.height,
          ),
        );
      }
      return ScheduledApiResponse.ok(
        CachedVideoMeta(
          bvid: detail.bvid ?? bvid,
          aid: detail.aid,
          title: detail.title ?? bvid,
          desc: detail.desc ?? '',
          upName: detail.owner?.name ?? '',
          upMid: detail.owner?.mid,
          cover: detail.pic ?? '',
          pubdate: detail.pubdate ?? 0,
          duration: detail.duration ?? 0,
          play: detail.stat?.view ?? 0,
          pages: pages,
          fetchedAtMs: nowMs,
        ),
      );
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<List<String>>> fetchVideoTags({
    required String bvid,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final account = resolveFetchAccount(accountSelection);
    final res = await Request().get(
      Api.videoTags,
      queryParameters: {'bvid': bvid},
      options: _opts(account),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: _extractMessage(res.data),
      );
    }
    try {
      final list = res.data['data'];
      final tags = <String>[];
      if (list is List) {
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            final name = VideoTagItem.fromJson(item).tagName?.trim() ?? '';
            if (name.isNotEmpty) tags.add(name);
          } else if (item is Map) {
            final name =
                VideoTagItem.fromJson(Map<String, dynamic>.from(item))
                    .tagName
                    ?.trim() ??
                '';
            if (name.isNotEmpty) tags.add(name);
          }
        }
      }
      tags.sort();
      return ScheduledApiResponse.ok(tags);
    } catch (e) {
      return ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: e.toString(),
      );
    }
  }

  @override
  Future<ScheduledApiResponse<SubtitleFetchResult>> fetchSubtitleTracks({
    required String bvid,
    int? aid,
    required int cid,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final account = resolveFetchAccount(accountSelection);
    final params = await WbiSign.makSign({
      'bvid': bvid,
      'cid': cid,
      'aid': ?aid,
    });
    final res = await Request().get(
      Api.playInfo,
      queryParameters: params,
      options: _opts(account),
    );
    final failure = classifyBiliResponse(res.statusCode, res.data);
    if (failure != .none) {
      return ScheduledApiResponse.failed(
        failureKind: failure,
        code: _extractCode(res.data) ?? res.statusCode,
        message: failure == .voucher ? 'v_voucher' : _extractMessage(res.data),
      );
    }
    try {
      final info = PlayInfoData.fromJson(
        Map<String, dynamic>.from(res.data['data'] as Map),
      );
      final tracks = info.subtitle?.subtitles ?? const [];
      if (tracks.isNotEmpty) {
        return ScheduledApiResponse.ok(
          SubtitleFetchResult(tracks: tracks, via: 'track'),
        );
      }
    } catch (_) {}

    // Fallback to DmGrpc.dmView (supporting isolated fetch account).
    if (aid != null && aid > 0) {
      final grpcTracks = await _fetchDmViewSubtitles(
        aid: aid,
        cid: cid,
        account: account,
      );
      if (grpcTracks != null && grpcTracks.isNotEmpty) {
        return ScheduledApiResponse.ok(
          SubtitleFetchResult(tracks: grpcTracks, via: 'dm_grpc'),
        );
      }
    }

    return const ScheduledApiResponse.ok(
      SubtitleFetchResult(tracks: [], via: 'track'),
    );
  }

  Future<List<Subtitle>?> _fetchDmViewSubtitles({
    required int aid,
    required int cid,
    required Account account,
  }) async {
    if (identical(account, Accounts.main)) {
      final res = await DmGrpc.dmView(aid, cid);
      if (res case Success(:final response)) {
        return DmGrpc.dmViewToSubtitle(response);
      }
      return null;
    }

    try {
      final req = DmViewReq(pid: Int64(aid), oid: Int64(cid), type: 1);
      final response = await Request().post<Uint8List>(
        HttpString.appBaseUrl + GrpcUrl.dmView,
        data: GrpcReq.compressProtobuf(req.writeToBuffer()),
        options: Options(
          contentType: 'application/grpc',
          responseType: ResponseType.bytes,
          extra: {'account': account},
        ),
      );
      if (response.headers.value('Grpc-Status') == '0' &&
          response.data is Uint8List) {
        final raw = GrpcReq.decompressProtobuf(response.data as Uint8List);
        final reply = DmViewReply.fromBuffer(raw);
        return DmGrpc.dmViewToSubtitle(reply);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<ScheduledApiResponse<List<SubtitleCue>>> downloadSubtitleJson({
    required String subtitleUrl,
  }) async {
    if (!isTrustedBilibiliSubtitleUrl(subtitleUrl)) {
      return const ScheduledApiResponse.failed(
        failureKind: .fatal,
        message: '不受信任的字幕地址域名',
      );
    }
    final res = await Request().get(
      subtitleUrl.http2https,
      options: Options(
        extra: const {'account': NoAccount()},
        validateStatus: _allow412,
      ),
    );
    if (res.statusCode == 412) {
      return const ScheduledApiResponse.failed(
        failureKind: .riskControl,
        code: -412,
        message: 'http_412',
      );
    }
    if (res.statusCode == null || res.statusCode! < 200 || res.statusCode! >= 300) {
      return ScheduledApiResponse.failed(
        failureKind: .retryable,
        code: res.statusCode,
        message: 'subtitle_http_${res.statusCode}',
      );
    }
    final cues = parseSubtitleBodyJson(res.data);
    return ScheduledApiResponse.ok(cues);
  }

  @override
  Future<ScheduledApiResponse<AiConclusionParseResult>> fetchAiConclusion({
    required String bvid,
    required int cid,
    int? upMid,
    required ContentFetchAccountSelection accountSelection,
  }) async {
    final account = resolveFetchAccount(accountSelection);
    final params = await WbiSign.makSign({
      'bvid': bvid,
      'cid': cid,
      'up_mid': ?upMid,
    });
    final res = await Request().get(
      Api.aiConclusion,
      queryParameters: params,
      options: _opts(account),
    );
    final parsed = parseAiConclusionResponse(res.statusCode, res.data);
    switch (parsed.status) {
      case .riskControl:
        return ScheduledApiResponse.failed(
          failureKind: .riskControl,
          code: parsed.code,
          message: parsed.message,
        );
      case .unauthorized:
        return ScheduledApiResponse.failed(
          failureKind: .unauthorized,
          code: parsed.code,
          message: parsed.message,
        );
      case .retryableFailure:
        return ScheduledApiResponse.failed(
          failureKind: .retryable,
          code: parsed.code,
          message: parsed.message,
        );
      case .failure:
        return ScheduledApiResponse.failed(
          failureKind: .fatal,
          code: parsed.code,
          message: parsed.message,
        );
      case .available || .queued || .noSpeech || .noSummary || .unsupported:
        return ScheduledApiResponse.ok(parsed);
    }
  }
}
