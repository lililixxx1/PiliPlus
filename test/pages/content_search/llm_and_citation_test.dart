import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/candidate.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:PiliPlus/pages/content_search/services/llm_service.dart';
import 'package:PiliPlus/utils/storage_key.dart';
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

    test('parses multi-part citations [BV P2 mm:ss] and checks per-part duration', () {
      final segs = CitationParser.parse(
        '[BV1ab411c7mD P2 01:20] [BV1ab411c7mD P1 05:00]',
        videoPartDurationsSec: const {
          'BV1ab411c7mD': {1: 120, 2: 200},
        },
      );
      final links = segs.whereType<CitationLinkSegment>().toList();
      expect(links.length, 1);
      expect(links.first.part, 2);
      expect(links.first.seconds, 80);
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
      expect(
        LlmService.normalizeChatEndpoint('https://api.anthropic.com', .anthropic),
        'https://api.anthropic.com/v1/messages',
      );
      expect(
        LlmService.normalizeChatEndpoint(
          'https://api.anthropic.com/v1',
          .anthropic,
        ),
        'https://api.anthropic.com/v1/messages',
      );
      expect(
        LlmService.normalizeChatEndpoint(
          'https://relay.example.com/custom/msg#',
          .anthropic,
        ),
        'https://relay.example.com/custom/msg',
      );
      expect(
        LlmService.resolveModelsUrl(
          'https://api.anthropic.com/v1/messages',
          .anthropic,
        ),
        'https://api.anthropic.com/v1/models',
      );
      for (final preset in kLlmPresets) {
        expect(
          () => LlmService.validateBaseUri(preset.baseUrl),
          returnsNormally,
        );
      }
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
      expect(captured?.headers['x-goog-api-key'], 'AIzaSyFakeKeyForTesting123456');
      expect(captured?.headers.containsKey('cookie'), isFalse);
    });

    test('Anthropic request sends x-api-key and anthropic-version and parses text blocks', () async {
      RequestOptions? captured;
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) async {
          captured = options;
          return ResponseBody.fromString(
            jsonEncode({
              'content': [
                {'type': 'text', 'text': 'Claude 回答 '},
                {'type': 'text', 'text': '[BV1ab411c7mD 01:15]'},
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
          provider: .anthropic,
          baseUrl: 'https://api.anthropic.com/v1',
          apiKey: 'sk-ant-test1234567890',
          model: 'claude-sonnet-4-5',
        ),
        question: '总结核心',
        results: sampleResults,
      );
      expect(answer, 'Claude 回答 [BV1ab411c7mD 01:15]');
      expect(captured?.uri.toString(), 'https://api.anthropic.com/v1/messages');
      expect(captured?.headers['x-api-key'], 'sk-ant-test1234567890');
      expect(captured?.headers['anthropic-version'], '2023-06-01');
      expect(captured?.headers.containsKey('cookie'), isFalse);
      final body = captured?.data as Map<String, dynamic>;
      expect(body['max_tokens'], 2048);
      expect(body['system'], isA<String>());
    });

    test('Anthropic listModels parses data[].id', () async {
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) async {
          expect(options.headers['anthropic-version'], '2023-06-01');
          return ResponseBody.fromString(
            jsonEncode({
              'data': [
                {'id': 'claude-sonnet-4-5'},
                {'id': 'claude-haiku-4-5'},
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
      final service = LlmService(dio: dio);
      final models = await service.listModels(
        const LlmConfig(
          provider: .anthropic,
          baseUrl: 'https://api.anthropic.com/v1',
          apiKey: 'sk-ant-test1234567890',
        ),
      );
      expect(models, ['claude-haiku-4-5', 'claude-sonnet-4-5']);
    });

    test('multi-turn history skips error turns and keeps grounding context in turn 1', () async {
      final capturedBodies = <Map<String, dynamic>>[];
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) async {
          capturedBodies.add(Map<String, dynamic>.from(options.data as Map));
          return ResponseBody.fromString(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '精简回答'},
                },
              ],
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'Gemini 精简回答'},
                    ],
                  },
                },
              ],
              'content': [
                {'type': 'text', 'text': 'Claude 精简回答'},
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
      final service = LlmService(dio: dio);
      const history = [
        AiChatTurn(role: .user, content: '第一轮问题', createdAtMs: 1),
        AiChatTurn(role: .assistant, content: '第一轮回答', createdAtMs: 2),
        AiChatTurn(role: .user, content: '失败问题', createdAtMs: 3),
        AiChatTurn(
          role: .assistant,
          content: '',
          error: 'HTTP 500',
          createdAtMs: 4,
        ),
      ];

      await service.ask(
        config: const LlmConfig(provider: .openai, model: 'gpt-4o-mini'),
        question: '再精简成3条',
        results: sampleResults,
        history: history,
      );
      final openaiMsgs = capturedBodies[0]['messages'] as List<dynamic>;
      expect(openaiMsgs.length, 4); // system + user1 + assistant1 + user2
      expect(openaiMsgs[1]['role'], 'user');
      expect(openaiMsgs[1]['content'], contains('核心结论在这里'));
      expect(openaiMsgs[1]['content'], contains('第一轮问题'));
      expect(openaiMsgs[2]['role'], 'assistant');
      expect(openaiMsgs[2]['content'], '第一轮回答');
      expect(openaiMsgs[3]['role'], 'user');
      expect(openaiMsgs[3]['content'], contains('再精简成3条'));

      await service.ask(
        config: const LlmConfig(provider: .gemini, model: 'gemini-2.5-flash'),
        question: '再精简成3条',
        results: sampleResults,
        history: history,
      );
      final geminiContents = capturedBodies[1]['contents'] as List<dynamic>;
      expect(geminiContents.length, 3);
      expect(geminiContents[0]['role'], 'user');
      expect(geminiContents[1]['role'], 'model');
      expect(geminiContents[2]['role'], 'user');

      await service.ask(
        config: const LlmConfig(
          provider: .anthropic,
          model: 'claude-sonnet-4-5',
        ),
        question: '再精简成3条',
        results: sampleResults,
        history: history,
      );
      final anthropicMsgs = capturedBodies[2]['messages'] as List<dynamic>;
      expect(anthropicMsgs.length, 3);
      expect(anthropicMsgs[0]['role'], 'user');
      expect(anthropicMsgs[1]['role'], 'assistant');
      expect(anthropicMsgs[2]['role'], 'user');
    });

    test('buildSingleVideoPromptContext includes summary, outline, and evenly samples long subtitles', () {
      const meta = CachedVideoMeta(
        bvid: 'BV1ab411c7mD',
        title: '长视频测试',
        desc: '这是简介内容',
        upName: '测试UP',
        duration: 3600,
        fetchedAtMs: 1,
      );
      final longCues = [
        for (var i = 0; i < 600; i++)
          SubtitleCue(
            from: i * 6.0,
            to: i * 6.0 + 5.0,
            content: '第 $i 句字幕测试内容用来验证超长字幕均匀采样逻辑。',
          ),
      ];
      final content = CachedVideoContent(
        bvid: 'BV1ab411c7mD',
        cid: 123,
        summary: '视频官方 AI 总结内容',
        outlines: const [
          OutlineSection(
            title: '第一章',
            parts: [OutlinePart(timestamp: 125, content: '关键转折点')],
          ),
        ],
        subtitleCues: longCues,
        updatedAtMs: 1,
      );

      final ctx = LlmService.buildSingleVideoPromptContext(
        meta: meta,
        content: content,
        question: '总结要点',
        maxChars: 2500,
      );
      expect(ctx, contains('视频官方 AI 总结内容'));
      expect(ctx, contains('[BV1ab411c7mD 02:05] 关键转折点'));
      expect(ctx, contains('均匀采样'));
      expect(ctx, contains('第 0 句字幕'));
      expect(ctx.length, lessThanOrEqualTo(2500 + 250));
    });

    test('buildAuthHeaders blocks API key reuse across mismatched host/port/provider', () {
      final scopeA = LlmConfig.credentialScopeKey(
        .openai,
        'https://service-a.example.com:8443/v1',
      );
      final scopeB = LlmConfig.credentialScopeKey(
        .openai,
        'https://service-a.example.com:9443/v1',
      );
      expect(scopeA, isNot(scopeB));

      final mismatched = LlmConfig(
        provider: .openai,
        baseUrl: 'https://service-b.example.com/v1',
        apiKey: 'sk-from-service-a',
        apiKeyScope: scopeA,
      );
      expect(() => LlmService.buildAuthHeaders(mismatched), throwsA(isA<LlmException>()));
      expect(
        const LlmConfig(
          provider: .openai,
          baseUrl: 'https://service-a.example.com:8443/v1',
        ).hasSameServiceTarget(
          const LlmConfig(
            provider: .openai,
            baseUrl: 'https://service-a.example.com:9443/v1',
          ),
        ),
        isFalse,
      );
    });

    test('buildPromptContext emits P<n> tags for multi-part hits', () {
      const multiMeta = CachedVideoMeta(
        bvid: 'BV1ab411c7mD',
        title: '多P视频',
        pages: [
          VideoPageMeta(page: 1, cid: 11, duration: 180),
          VideoPageMeta(page: 2, cid: 22, duration: 180),
        ],
        fetchedAtMs: 1,
      );
      const multiResults = [
        VideoSearchResult(
          candidate: ContentSearchCandidate(
            bvid: 'BV1ab411c7mD',
            title: '多P视频',
          ),
          meta: multiMeta,
          hits: [
            ContentHit(
              source: .subtitle,
              part: 2,
              cid: 22,
              fromSec: 80,
              content: '仅 P2 命中',
            ),
          ],
        ),
      ];
      final prompt = LlmService.buildPromptContext(
        question: '总结',
        results: multiResults,
      );
      expect(prompt, contains('[BV1ab411c7mD P2 01:20]'));
    });
  });

  test('LlmConfig stores API keys isolated per target in secretBox and migrates legacy key', () async {
    final dir = await Directory.systemTemp.createTemp('pili-llm-cfg-test-');
    Hive.init(dir.path);
    final box = await Hive.openBox<dynamic>('settingTest');
    final secretBox = await Hive.openBox<String>('secretTest');
    try {
      // Legacy migration test.
      await box.put(SettingBoxKey.contentSearchLlmProvider, 'openai');
      await box.put(
        SettingBoxKey.contentSearchLlmBaseUrl,
        'https://api.deepseek.com',
      );
      await box.put(SettingBoxKey.contentSearchLlmApiKey, 'sk-legacy-deepseek');
      await LlmConfig.migrateLegacyApiKey(box, secretBox);
      expect(box.containsKey(SettingBoxKey.contentSearchLlmApiKey), isFalse);
      expect(
        LlmConfig.loadApiKeyForScope(
          secretBox,
          .openai,
          'https://api.deepseek.com',
        ),
        'sk-legacy-deepseek',
      );

      // Save Gemini key; setting box must never contain key plaintext.
      const cfg = LlmConfig(
        provider: .gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        apiKey: 'AIzaTestKey',
        model: 'gemini-2.5-flash',
      );
      await cfg.saveToBox(box, secretBox: secretBox);
      expect(box.containsKey(SettingBoxKey.contentSearchLlmApiKey), isFalse);
      final loaded = LlmConfig.loadFromBox(box, secretBox: secretBox);
      expect(loaded.provider, LlmProvider.gemini);
      expect(loaded.baseUrl, cfg.baseUrl);
      expect(loaded.apiKey, cfg.apiKey);
      expect(loaded.model, cfg.model);

      // Switching to Anthropic does not expose Gemini key and keeps DeepSeek key isolated.
      const claudeCfg = LlmConfig(
        provider: .anthropic,
        baseUrl: 'https://api.anthropic.com/v1',
        apiKey: 'sk-ant-test',
        model: 'claude-sonnet-4-5',
      );
      await claudeCfg.saveToBox(box, secretBox: secretBox);
      expect(box.containsKey(SettingBoxKey.contentSearchLlmApiKey), isFalse);
      final loadedClaude = LlmConfig.loadFromBox(box, secretBox: secretBox);
      expect(loadedClaude.provider, LlmProvider.anthropic);
      expect(loadedClaude.apiKey, 'sk-ant-test');
      expect(
        LlmConfig.loadApiKeyForScope(
          secretBox,
          .gemini,
          'https://generativelanguage.googleapis.com/v1beta',
        ),
        'AIzaTestKey',
      );
      expect(
        LlmConfig.loadApiKeyForScope(
          secretBox,
          .openai,
          'https://api.deepseek.com',
        ),
        'sk-legacy-deepseek',
      );
    } finally {
      await box.close();
      await secretBox.close();
      await Hive.close();
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
    }
  });
}
