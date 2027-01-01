import 'dart:convert';

import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:hive_ce/hive.dart';

class CacheStats {
  const CacheStats({
    required this.metaCount,
    required this.contentCount,
    required this.approxBytes,
  });

  final int metaCount;
  final int contentCount;
  final int approxBytes;
}

class CachedVideoBundle {
  const CachedVideoBundle({
    required this.meta,
    required this.contents,
  });

  final CachedVideoMeta meta;
  final List<CachedVideoContent> contents;
}

class ContentSearchCache {
  ContentSearchCache({
    Box<String>? box,
    DateTime Function()? now,
  }) : _boxOverride = box,
       _now = now ?? DateTime.now;

  static const Duration metaTtl = Duration(days: 7);
  static const Duration contentTtl = Duration(days: 30);
  static const Duration negativeTtl = Duration(hours: 24);

  static const String _metaPrefix = 'meta:';
  static const String _contentPrefix = 'src:';

  final Box<String>? _boxOverride;
  final DateTime Function() _now;

  Box<String> get _box => _boxOverride ?? GStorage.contentSearchCache;

  int get _nowMs => _now().millisecondsSinceEpoch;

  static String metaKey(String bvid) => '$_metaPrefix$bvid';
  static String contentKey(String bvid, int cid) =>
      '$_contentPrefix${bvid}_$cid';

  CachedVideoMeta? getMeta(String bvid) {
    final raw = _box.get(metaKey(bvid));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final meta = CachedVideoMeta.fromJson(decoded);
      if (meta.bvid.isEmpty || _isExpired(meta.fetchedAtMs, metaTtl)) {
        return null;
      }
      return meta;
    } catch (_) {
      return null;
    }
  }

  Future<void> putMeta(CachedVideoMeta meta) {
    return _box.put(metaKey(meta.bvid), jsonEncode(meta.toJson()));
  }

  CachedVideoContent? sanitizeContent(CachedVideoContent raw) {
    final freshSub = hasFreshSubtitle(raw);
    final negSub = hasNegativeSubtitle(raw);
    final freshSum = hasFreshSummary(raw);
    final negSum = hasNegativeSummary(raw);
    if (!freshSub && !negSub && !freshSum && !negSum) {
      return null;
    }
    return raw.copyWith(
      clearSubtitleData: !freshSub,
      clearSubtitleMissing: !negSub,
      clearSummaryData: !freshSum,
      clearSummaryMissing: !negSum,
    );
  }

  CachedVideoContent? getContent(String bvid, int cid) {
    final raw = _box.get(contentKey(bvid, cid));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final content = CachedVideoContent.fromJson(decoded);
      if (content.bvid.isEmpty ||
          content.cid <= 0 ||
          _isExpired(content.updatedAtMs, contentTtl)) {
        return null;
      }
      return sanitizeContent(content);
    } catch (_) {
      return null;
    }
  }

  Future<CachedVideoContent> mergeContent({
    required String bvid,
    required int cid,
    int part = 1,
    required CachedVideoContent Function(CachedVideoContent current) updater,
  }) async {
    final existing =
        getContent(bvid, cid) ??
        CachedVideoContent(
          bvid: bvid,
          cid: cid,
          part: part,
          updatedAtMs: _nowMs,
        );
    final updated = updater(existing).copyWith(
      bvid: bvid,
      cid: cid,
      updatedAtMs: _nowMs,
    );
    await _box.put(contentKey(bvid, cid), jsonEncode(updated.toJson()));
    return updated;
  }

  bool hasFreshSubtitle(CachedVideoContent? content) {
    if (content == null) return false;
    final fetchedAt = content.subtitleFetchedAtMs;
    if (fetchedAt == null || content.subtitleCues == null) return false;
    return !_isExpired(fetchedAt, contentTtl);
  }

  bool hasNegativeSubtitle(CachedVideoContent? content) {
    if (content == null) return false;
    final missingAt = content.subtitleMissingAtMs;
    if (missingAt == null) return false;
    return !_isExpired(missingAt, negativeTtl);
  }

  bool hasFreshSummary(CachedVideoContent? content) {
    if (content == null) return false;
    final fetchedAt = content.summaryFetchedAtMs;
    if (fetchedAt == null) return false;
    final hasData =
        (content.summary?.isNotEmpty ?? false) ||
        (content.outlines?.isNotEmpty ?? false);
    if (!hasData) return false;
    return !_isExpired(fetchedAt, contentTtl);
  }

  bool hasNegativeSummary(CachedVideoContent? content) {
    if (content == null) return false;
    final missingAt = content.summaryMissingAtMs;
    if (missingAt == null) return false;
    return !_isExpired(missingAt, negativeTtl);
  }

  List<CachedVideoBundle> loadAllValidCachedVideos() {
    final metas = <String, CachedVideoMeta>{};
    final contentsByBvid = <String, List<CachedVideoContent>>{};

    for (final entry in _box.toMap().entries) {
      final key = entry.key;
      final raw = entry.value;
      if (key is! String || raw.isEmpty) continue;

      if (key.startsWith(_metaPrefix)) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) continue;
          final meta = CachedVideoMeta.fromJson(decoded);
          if (meta.bvid.isEmpty || _isExpired(meta.fetchedAtMs, metaTtl)) {
            continue;
          }
          metas[meta.bvid] = meta;
        } catch (_) {}
      } else if (key.startsWith(_contentPrefix)) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) continue;
          final content = CachedVideoContent.fromJson(decoded);
          if (content.bvid.isEmpty ||
              content.cid <= 0 ||
              _isExpired(content.updatedAtMs, contentTtl)) {
            continue;
          }
          final sanitized = sanitizeContent(content);
          if (sanitized == null) continue;
          (contentsByBvid[sanitized.bvid] ??= []).add(sanitized);
        } catch (_) {}
      }
    }

    final result = <CachedVideoBundle>[];
    final seenBvids = <String>{};

    for (final meta in metas.values) {
      seenBvids.add(meta.bvid);
      final contents = (contentsByBvid[meta.bvid] ?? <CachedVideoContent>[])
        ..sort((a, b) => a.part.compareTo(b.part));
      result.add(CachedVideoBundle(meta: meta, contents: contents));
    }

    // Include valid content entries even if their 7-day ViewMeta expired.
    for (final entry in contentsByBvid.entries) {
      if (seenBvids.contains(entry.key)) continue;
      final contents = entry.value..sort((a, b) => a.part.compareTo(b.part));
      final synthMeta = CachedVideoMeta(
        bvid: entry.key,
        title: entry.key,
        pages: contents
            .map((e) => VideoPageMeta(page: e.part, cid: e.cid))
            .toList(),
        fetchedAtMs: contents.first.updatedAtMs,
      );
      result.add(CachedVideoBundle(meta: synthMeta, contents: contents));
    }

    result.sort((a, b) => b.meta.fetchedAtMs.compareTo(a.meta.fetchedAtMs));
    return result;
  }

  Future<int> pruneExpired() async {
    final keysToDelete = <dynamic>[];
    final entriesToRewrite = <String, String>{};
    for (final entry in _box.toMap().entries) {
      final key = entry.key;
      final raw = entry.value;
      if (key is! String || raw.isEmpty) {
        keysToDelete.add(key);
        continue;
      }
      if (key.startsWith(_metaPrefix)) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) {
            keysToDelete.add(key);
            continue;
          }
          final meta = CachedVideoMeta.fromJson(decoded);
          if (meta.bvid.isEmpty || _isExpired(meta.fetchedAtMs, metaTtl)) {
            keysToDelete.add(key);
          }
        } catch (_) {
          keysToDelete.add(key);
        }
      } else if (key.startsWith(_contentPrefix)) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) {
            keysToDelete.add(key);
            continue;
          }
          final content = CachedVideoContent.fromJson(decoded);
          if (content.bvid.isEmpty ||
              content.cid <= 0 ||
              _isExpired(content.updatedAtMs, contentTtl)) {
            keysToDelete.add(key);
            continue;
          }
          final sanitized = sanitizeContent(content);
          if (sanitized == null) {
            keysToDelete.add(key);
          } else {
            final reencoded = jsonEncode(sanitized.toJson());
            if (reencoded != raw) {
              entriesToRewrite[key] = reencoded;
            }
          }
        } catch (_) {
          keysToDelete.add(key);
        }
      }
    }
    if (keysToDelete.isNotEmpty) {
      await _box.deleteAll(keysToDelete);
    }
    if (entriesToRewrite.isNotEmpty) {
      await _box.putAll(entriesToRewrite);
    }
    return keysToDelete.length + entriesToRewrite.length;
  }

  Future<void> clearAll() => _box.clear();

  CacheStats getStats() {
    var metaCount = 0;
    var contentCount = 0;
    var approxBytes = 0;
    for (final entry in _box.toMap().entries) {
      final key = entry.key;
      final raw = entry.value;
      if (key is String) {
        if (key.startsWith(_metaPrefix)) {
          metaCount++;
        } else if (key.startsWith(_contentPrefix)) {
          contentCount++;
        }
        approxBytes += key.length;
      }
      approxBytes += utf8.encode(raw).length;
    }
    return CacheStats(
      metaCount: metaCount,
      contentCount: contentCount,
      approxBytes: approxBytes,
    );
  }

  bool _isExpired(int timestampMs, Duration ttl) {
    if (timestampMs <= 0) return true;
    return _nowMs - timestampMs > ttl.inMilliseconds;
  }
}
