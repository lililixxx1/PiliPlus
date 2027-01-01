import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/services/content_bili_api.dart';
import 'package:PiliPlus/pages/content_search/services/fetch_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isTrustedBilibiliSubtitleUrl', () {
    test('allows protocol-relative and https bilibili/hdslb hosts', () {
      expect(
        isTrustedBilibiliSubtitleUrl('//aisubtitle.hdslb.com/bfs/ai_sub.json?auth_key=1'),
        isTrue,
      );
      expect(
        isTrustedBilibiliSubtitleUrl('https://i0.hdslb.com/sub.json'),
        isTrue,
      );
      expect(
        isTrustedBilibiliSubtitleUrl('https://api.bilibili.com/sub.json'),
        isTrue,
      );
    });

    test('rejects untrusted hosts, userinfo, and non-https schemes', () {
      expect(isTrustedBilibiliSubtitleUrl('https://evil.com/sub.json'), isFalse);
      expect(
        isTrustedBilibiliSubtitleUrl('https://fakehdslb.com/sub.json'),
        isFalse,
      );
      expect(
        isTrustedBilibiliSubtitleUrl('https://user:pass@aisubtitle.hdslb.com/a.json'),
        isFalse,
      );
      expect(isTrustedBilibiliSubtitleUrl('ftp://aisubtitle.hdslb.com/a.json'), isFalse);
    });
  });

  group('subtitle parsing & track selection', () {
    test('parses mock subtitle JSON body skipping empty rows', () {
      final cues = parseSubtitleBodyJson({
        'body': [
          {'from': 1.2, 'to': 3.4, 'content': '  你好世界 '},
          {'from': 4.0, 'to': 5.0, 'content': '   '},
          {'from': 6, 'to': 9, 'content': '第二句'},
        ],
      });
      expect(cues.length, 2);
      expect(cues[0].from, 1.2);
      expect(cues[0].content, '你好世界');
      expect(cues[1].from, 6.0);
    });

    test('prefers manual zh over ai-zh over en', () {
      final en = Subtitle(
        id: 1,
        lan: 'en-US',
        subtitleUrl: '//aisubtitle.hdslb.com/en.json',
      );
      final aiZh = Subtitle(
        id: 2,
        lan: 'ai-zh',
        isAi: true,
        subtitleUrl: '//aisubtitle.hdslb.com/ai.json',
      );
      final zh = Subtitle(
        id: 3,
        lan: 'zh-CN',
        isAi: false,
        subtitleUrl: '//aisubtitle.hdslb.com/zh.json',
      );
      expect(selectPreferredSubtitleTrack([en, aiZh])?.lan, 'ai-zh');
      expect(selectPreferredSubtitleTrack([en, aiZh, zh])?.lan, 'zh-CN');
    });
  });

  group('parseAiConclusionResponse', () {
    test('extracts summary, outline, and fallback subtitle cues', () {
      final res = parseAiConclusionResponse(200, {
        'code': 0,
        'data': {
          'code': 0,
          'stid': '999',
          'model_result': {
            'summary': '这是总结',
            'outline': [
              {
                'title': '第一部分',
                'part_outline': [
                  {'timestamp': 65, 'content': '开场引入'},
                ],
              },
            ],
            'subtitle': [
              {
                'title': '正文',
                'part_subtitle': [
                  {
                    'start_timestamp': 10.5,
                    'end_timestamp': 14.0,
                    'content': '兜底字幕内容',
                  },
                ],
              },
            ],
          },
        },
      });
      expect(res.status, AiConclusionStatus.available);
      expect(res.summary, '这是总结');
      expect(res.outlines.first.parts.first.timestamp, 65);
      expect(res.fallbackCues.length, 1);
      expect(res.fallbackCues.first.from, 10.5);
      expect(res.fallbackCues.first.content, '兜底字幕内容');
    });

    test('diagnoses queued, noSpeech, unsupported, unauthorized, and riskControl', () {
      expect(
        parseAiConclusionResponse(200, {
          'code': 0,
          'data': {'code': 1, 'stid': '0'},
        }).status,
        AiConclusionStatus.queued,
      );
      expect(
        parseAiConclusionResponse(200, {
          'code': 0,
          'data': {'code': 1, 'stid': ''},
        }).status,
        AiConclusionStatus.noSpeech,
      );
      expect(
        parseAiConclusionResponse(200, {
          'code': 0,
          'data': {'code': -1, 'stid': ''},
        }).status,
        AiConclusionStatus.unsupported,
      );
      expect(
        parseAiConclusionResponse(200, {'code': -101}).status,
        AiConclusionStatus.unauthorized,
      );
      expect(
        parseAiConclusionResponse(412, {'code': -412}).status,
        AiConclusionStatus.riskControl,
      );
      expect(
        parseAiConclusionResponse(200, {'code': -352}).status,
        AiConclusionStatus.riskControl,
      );
    });
  });

  group('classifyBiliResponse', () {
    test('detects v_voucher, -412, -352, HTTP 412, and -101', () {
      expect(
        classifyBiliResponse(200, {
          'code': 0,
          'data': {'v_voucher': 'voucher_abc'},
        }),
        ApiFailureKind.voucher,
      );
      expect(classifyBiliResponse(412, null), ApiFailureKind.riskControl);
      expect(classifyBiliResponse(200, {'code': -352}), ApiFailureKind.riskControl);
      expect(classifyBiliResponse(200, {'code': -101}), ApiFailureKind.unauthorized);
      expect(classifyBiliResponse(200, {'code': 0, 'data': {}}), ApiFailureKind.none);
    });
  });

  group('ScopeTargetParser', () {
    test('parses UP mid, fav media_id, season/series URLs, and BV list', () {
      expect(ScopeTargetParser.parseUpMid('517327498'), 517327498);
      expect(
        ScopeTargetParser.parseUpMid('https://space.bilibili.com/517327498/video'),
        517327498,
      );
      expect(ScopeTargetParser.parseFavMediaId('https://www.bilibili.com/medialist/detail/ml123456'), 123456);
      expect(ScopeTargetParser.parseFavMediaId('https://space.bilibili.com/1/favlist?fid=7890'), 7890);

      final season = ScopeTargetParser.parseSeasonTarget(
        'https://space.bilibili.com/12345/channel/collectiondetail?sid=67890',
      );
      expect(season?.mid, 12345);
      expect(season?.id, 67890);
      expect(season?.isSeries, isFalse);

      final series = ScopeTargetParser.parseSeasonTarget(
        'https://space.bilibili.com/12345/lists/54321?type=series',
      );
      expect(series?.mid, 12345);
      expect(series?.id, 54321);
      expect(series?.isSeries, isTrue);

      final bvids = ScopeTargetParser.parseBvids(
        'bv1ab411c7mD, https://www.bilibili.com/video/BV1xx411c7mD BV1ab411c7mD',
      );
      expect(bvids, ['BV1ab411c7mD', 'BV1xx411c7mD']);
    });
  });
}
