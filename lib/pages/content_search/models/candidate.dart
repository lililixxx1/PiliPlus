import 'package:PiliPlus/utils/id_utils.dart';

class ContentSearchCandidate {
  const ContentSearchCandidate({
    required this.bvid,
    this.aid,
    this.cid,
    this.title = '',
    this.upName = '',
    this.upMid,
    this.cover = '',
    this.pubdate = 0,
    this.duration = 0,
    this.play = 0,
    this.desc = '',
  });

  final String bvid;
  final int? aid;
  final int? cid;
  final String title;
  final String upName;
  final int? upMid;
  final String cover;
  final int pubdate;
  final int duration;
  final int play;
  final String desc;
}

typedef SeasonTarget = ({int? mid, int? id, bool isSeries});

abstract final class ScopeTargetParser {
  static final _spaceMidRegex = RegExp(
    r'space\.bilibili\.com/(\d+)',
    caseSensitive: false,
  );
  static final _uidPrefixRegex = RegExp(
    r'^uid\s*[:：]\s*(\d+)$',
    caseSensitive: false,
  );
  static final _fidRegex = RegExp(r'[?&]fid=(\d+)', caseSensitive: false);
  static final _mediaIdRegex = RegExp(
    r'[?&]media_id=(\d+)',
    caseSensitive: false,
  );
  static final _mlRegex = RegExp(r'(?:^|/)ml(\d+)(?:$|[/?#])', caseSensitive: false);
  static final _collectionSidRegex = RegExp(
    r'space\.bilibili\.com/(\d+)/channel/collectiondetail\?[^\s#]*\bsid=(\d+)',
    caseSensitive: false,
  );
  static final _seriesDetailRegex = RegExp(
    r'space\.bilibili\.com/(\d+)/channel/seriesdetail\?[^\s#]*\bsid=(\d+)',
    caseSensitive: false,
  );
  static final _listsRegex = RegExp(
    r'space\.bilibili\.com/(\d+)/lists/(\d+)',
    caseSensitive: false,
  );
  static final _seasonIdRegex = RegExp(
    r'[?&]season_id=(\d+)',
    caseSensitive: false,
  );
  static final _seriesIdRegex = RegExp(
    r'[?&]series_id=(\d+)',
    caseSensitive: false,
  );
  static final _typeSeriesRegex = RegExp(
    r'[?&]type=series\b',
    caseSensitive: false,
  );

  static int? parseUpMid(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    if (IdUtils.digitOnlyRegExp.hasMatch(text)) {
      return int.tryParse(text);
    }
    final uidMatch = _uidPrefixRegex.firstMatch(text);
    if (uidMatch != null) {
      return int.tryParse(uidMatch.group(1)!);
    }
    final spaceMatch = _spaceMidRegex.firstMatch(text);
    if (spaceMatch != null) {
      return int.tryParse(spaceMatch.group(1)!);
    }
    return null;
  }

  static int? parseFavMediaId(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    if (IdUtils.digitOnlyRegExp.hasMatch(text)) {
      return int.tryParse(text);
    }
    final fidMatch = _fidRegex.firstMatch(text);
    if (fidMatch != null) {
      return int.tryParse(fidMatch.group(1)!);
    }
    final mediaIdMatch = _mediaIdRegex.firstMatch(text);
    if (mediaIdMatch != null) {
      return int.tryParse(mediaIdMatch.group(1)!);
    }
    final mlMatch = _mlRegex.firstMatch(text);
    if (mlMatch != null) {
      return int.tryParse(mlMatch.group(1)!);
    }
    return null;
  }

  static SeasonTarget? parseSeasonTarget(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final collectionMatch = _collectionSidRegex.firstMatch(text);
    if (collectionMatch != null) {
      return (
        mid: int.tryParse(collectionMatch.group(1)!),
        id: int.tryParse(collectionMatch.group(2)!),
        isSeries: false,
      );
    }

    final seriesDetailMatch = _seriesDetailRegex.firstMatch(text);
    if (seriesDetailMatch != null) {
      return (
        mid: int.tryParse(seriesDetailMatch.group(1)!),
        id: int.tryParse(seriesDetailMatch.group(2)!),
        isSeries: true,
      );
    }

    final listsMatch = _listsRegex.firstMatch(text);
    if (listsMatch != null) {
      return (
        mid: int.tryParse(listsMatch.group(1)!),
        id: int.tryParse(listsMatch.group(2)!),
        isSeries: _typeSeriesRegex.hasMatch(text),
      );
    }

    final seriesIdMatch = _seriesIdRegex.firstMatch(text);
    if (seriesIdMatch != null) {
      final midMatch = _spaceMidRegex.firstMatch(text);
      return (
        mid: midMatch != null ? int.tryParse(midMatch.group(1)!) : null,
        id: int.tryParse(seriesIdMatch.group(1)!),
        isSeries: true,
      );
    }

    final seasonIdMatch = _seasonIdRegex.firstMatch(text);
    if (seasonIdMatch != null) {
      final midMatch = _spaceMidRegex.firstMatch(text);
      return (
        mid: midMatch != null ? int.tryParse(midMatch.group(1)!) : null,
        id: int.tryParse(seasonIdMatch.group(1)!),
        isSeries: false,
      );
    }

    if (IdUtils.digitOnlyRegExp.hasMatch(text)) {
      return (mid: null, id: int.tryParse(text), isSeries: false);
    }

    return null;
  }

  static List<String> parseBvids(String raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final match in IdUtils.bvRegex.allMatches(raw)) {
      final matched = match.group(0);
      if (matched == null || matched.length < 3) continue;
      final normalized = 'BV${matched.substring(2)}';
      if (seen.add(normalized)) {
        result.add(normalized);
      }
    }
    return result;
  }
}
