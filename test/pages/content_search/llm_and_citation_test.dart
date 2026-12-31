import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:PiliPlus/pages/content_search/services/llm_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  group('CitationParser', () {
    test('parses mm:ss, h:mm:ss, fullwidth colon, and range citations', () {
      final segs = CitationParser.parse(
        '见 [BV1ab411c7mD 02:15]、[BV1xx411c7mD 1:02:03] 和 [bv1ab411c7mD 01：10-01：30]。',
      );
      final links = segs.whereType<CitationLinkSegment>().toList();
      expect(links.length, 3);
      expect(links[0].bvid, 'BV1ab411c7mD');
      expect(links[0].seconds, 135);
      expect(links[0].progressMs, 135000);
      expect(links[1].seconds, 3723);
      expect(links[2].bvid, 'BV1ab411c7mD');
      expect(links[2].seconds, 70);
    });

    test('rejects invalid seconds >= 60 and out-of-duration hallucinations', () {
      final segs = CitationParser.parse(
        '[BV1ab411c7mD 02:99] [BV1ab411c7mD 10:00] [BV1ab411c7mD 01:00]',
        videoDurationsSec: const {'BV1ab411c7mD': 120},
      );
      final links = segs.whereType<CitationLinkSegment>().toList();
      expect(links.length, 1);
      expect(links.first.seconds, 60);
    });
  });

  group('LlmService endpoint normalization & security', () {
    test('normalizes OpenAI and Gemini endpoints and supports # exact URL', () {
      expect(
        LlmService.normalizeChatEndpoint('https://api.openai.com', .openai),
        'https://api.openai.com/v1/chat/completions',
      );
      expect(
        LlmService.normalizeChatEndpoint('https://relay.example.com/v1', .openai),
        'https://relay.example.com/v1/chat/completions',
      );
      expect(
        LlmService.normalizeChatEndpoint('http://192.168.1.10:11434/v1', .openai),
        'http://192.168.1.10:11434/v1/chat/completions',
      );
      expect(
        LlmService.normalizeChatEndpoint('http://100.64.0.5:8080/custom/chat#', .openai),
        'http://100.64.0.5:8080/custom/chat',
      );
      expect(
        LlmService.resolveGenerateUrl(
          const LlmConfig(
            provider: .gemini,
            baseUrl: 'https://generativelanguage.googleapis.com',
            model: 'gemini-2.5-flash',
          ),
        ),
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
      );
    });

    test('rejects public HTTP and API keys in query params', () {
      expect(
        () => LlmService.validateBaseUri('http://api.example.com/v1'),
        throwsA(isA<LlmException>()),
      );
      expect(
        () => LlmService.validateBaseUri(
          'https://generativelanguage.googleapis.com/v1beta?key=secret',
        ),
        throwsA(isA<LlmException>()),
      );
    });
  });

  group('LlmService mock Dio calls', () {
    const sampleResults = [
      VideoSearchResult(
        candidate: ContentSearchCandidate(
          bvid: 'BV1ab411c7mD',
          title: '测试视频',
          upName: 'UP',
        ),
        hits: [
          ContentHit(
            source: .subtitle,
            part: 1,
            cid: 1,
            fromSec: 75,
            content: '核心结论在这里',
          ),
        ],
      ),
    ];

    test('OpenAI request sends Bearer auth and never sends Cookie', () async {
      RequestOptions? captured;
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) async {
          captured = options;
          return ResponseBody.fromString(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '结论见 [BV1ab411c7mD 01:15]'},
                },
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
      final service = LlmService(dio: dio);
      final answer = await service.ask(
        config: const LlmConfig(
          provider: .openai,
          baseUrl: 'https://api.openai.com/v1',
          apiKey: 'sk-test1234567890',
          model: 'gpt-4o-mini',
        ),
        question: '总结核心',
        results: sampleResults,
      );
      expect(answer, contains('[BV1ab411c7mD 01:15]'));
      expect(captured?.headers['authorization'], 'Bearer sk-test1234567890');
      expect(captured?.headers.containsKey('cookie'), isFalse);
    });

    test('Gemini request sends x-goog-api-key header and never puts key in URL', () async {
      RequestOptions? captured;
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) async {
          captured = options;
          return ResponseBody.fromString(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'Gemini 回答 [BV1ab411c7mD 01:15]'},
                    ],
                  },
                },
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
      final service = LlmService(dio: dio);
      final answer = await service.ask(
        config: const LlmConfig(
          provider: .gemini,
          apiKey: 'AIzaSyFakeKeyForTesting123456',
          model: 'gemini-2.5-flash',
        ),
        question: '总结核心',
        results: sampleResults,
      );
      expect(answer, contains('Gemini 回答'));
      expect(captured?.uri.queryParameters.containsKey('key'), isFalse);
      expect(
        captured?.headers['x-goog-api-key'],
        'AIzaSyFakeKeyForTesting123456',
      );
      expect(captured?.headers.containsKey('cookie'), isFalse);
    });
  });

  test('LlmConfig persists to and restores from Hive setting box', () async {
    final dir = await Directory.systemTemp.createTemp('pili-llm-cfg-test-');
    Hive.init(dir.path);
    final box = await Hive.openBox<dynamic>('settingTest');
    try {
      const cfg = LlmConfig(
        provider: .gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        apiKey: 'AIzaTestKey',
        model: 'gemini-2.5-flash',
      );
      await cfg.saveToBox(box);
      final loaded = LlmConfig.loadFromBox(box);
      expect(loaded.provider, LlmProvider.gemini);
      expect(loaded.baseUrl, cfg.baseUrl);
      expect(loaded.apiKey, cfg.apiKey);
      expect(loaded.model, cfg.model);
    } finally {
      await box.close();
      await Hive.close();
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
    }
  });
}
