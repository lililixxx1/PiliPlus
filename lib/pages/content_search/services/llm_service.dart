import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:dio/dio.dart';

class LlmException implements Exception {
  const LlmException(this.message);
  final String message;

  @override
  String toString() => message;
}

class LlmService {
  LlmService({Dio? dio}) : _dio = dio ?? _createCleanDio();

  final Dio _dio;

  /// Clean Dio instance completely isolated from PiliPlus Request.dio so
  /// Bilibili cookies are never attached to third-party LLM requests.
  static Dio _createCleanDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 90),
        sendTimeout: const Duration(seconds: 30),
        validateStatus: (status) => status != null && status < 500,
      ),
    );
  }

  static final _ipv4Regex = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
  static final _genericVersionPathRegex = RegExp(
    r'(?:/v\d+(?:beta)?(?:/openai)?|/openai)$',
    caseSensitive: false,
  );
  static const _sensitiveQueryKeys = {
    'key',
    'api_key',
    'apikey',
    'token',
    'access_token',
    'bearer',
    'secret',
    'password',
    'auth',
  };
  static final _secretRedactRegex = RegExp(
    r'\b(sk-[A-Za-z0-9_-]{12,}|AIza[0-9A-Za-z_-]{20,})\b',
  );

  static bool isLocalOrPrivateHost(String rawHost) {
    final host = rawHost
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^\[|\]$'), '');
    if (host.isEmpty) return false;
    if (host == 'localhost' ||
        host == '::1' ||
        host.endsWith('.local') ||
        host.endsWith('.lan') ||
        host.endsWith('.home.arpa') ||
        host.endsWith('.internal')) {
      return true;
    }
    if ((host.startsWith('fc') ||
            host.startsWith('fd') ||
            host.startsWith('fe80:')) &&
        host.contains(':')) {
      return true;
    }
    final m = _ipv4Regex.firstMatch(host);
    if (m == null) return false;
    final o1 = int.tryParse(m.group(1) ?? '');
    final o2 = int.tryParse(m.group(2) ?? '');
    final o3 = int.tryParse(m.group(3) ?? '');
    final o4 = int.tryParse(m.group(4) ?? '');
    if (o1 == null || o2 == null || o3 == null || o4 == null) return false;
    if (o1 > 255 || o2 > 255 || o3 > 255 || o4 > 255) return false;
    return o1 == 127 ||
        o1 == 10 ||
        (o1 == 172 && o2 >= 16 && o2 <= 31) ||
        (o1 == 192 && o2 == 168) ||
        (o1 == 100 && o2 >= 64 && o2 <= 127);
  }

  static Uri validateBaseUri(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const LlmException('接口地址不能为空');
    }
    final forceExact = trimmed.endsWith('#') && !trimmed.substring(0, trimmed.length - 1).contains('#');
    final clean = forceExact ? trimmed.substring(0, trimmed.length - 1).trimRight() : trimmed;
    final uri = Uri.tryParse(clean);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const LlmException('接口地址格式无效');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      throw const LlmException('仅支持 HTTP / HTTPS 协议');
    }
    if (uri.userInfo.isNotEmpty || (!forceExact && uri.hasFragment)) {
      throw const LlmException('接口地址不允许包含用户名密码或非法片段');
    }
    for (final key in uri.queryParameters.keys) {
      if (_sensitiveQueryKeys.contains(key.trim().toLowerCase())) {
        throw const LlmException('请勿在 URL 参数中传递 API Key，请填入密钥输入框');
      }
    }
    if (scheme == 'http' && !isLocalOrPrivateHost(uri.host)) {
      throw const LlmException('公网地址必须使用 HTTPS（局域网/本机/Tailscale 可使用 HTTP）');
    }
    return uri;
  }

  static String normalizeChatEndpoint(String rawInput, LlmProvider provider) {
    final trimmed = rawInput.trim();
    final forceExact =
        trimmed.endsWith('#') &&
        !trimmed.substring(0, trimmed.length - 1).contains('#');
    final uri = validateBaseUri(trimmed);
    if (forceExact) return uri.toString();

    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    final lowerPath = path.toLowerCase();
    final String normalizedPath;
    switch (provider) {
      case .openai:
        if (lowerPath.endsWith('/chat/completions') ||
            lowerPath.endsWith('/completions')) {
          normalizedPath = path;
        } else if (path.isEmpty) {
          normalizedPath = '/v1/chat/completions';
        } else if (_genericVersionPathRegex.hasMatch(path)) {
          normalizedPath = '$path/chat/completions';
        } else {
          normalizedPath = '$path/v1/chat/completions';
        }
      case .gemini:
        if (lowerPath.contains(':generatecontent') ||
            lowerPath.contains(':streamgeneratecontent')) {
          normalizedPath = path;
        } else if (lowerPath.endsWith('/v1beta/openai/chat/completions')) {
          normalizedPath = path.substring(
            0,
            path.length - '/openai/chat/completions'.length,
          );
        } else if (lowerPath.endsWith('/v1beta/openai')) {
          normalizedPath = path.substring(0, path.length - '/openai'.length);
        } else if (path.isEmpty) {
          normalizedPath = '/v1beta';
        } else if (lowerPath.endsWith('/v1beta') || lowerPath.endsWith('/v1')) {
          normalizedPath = path;
        } else {
          normalizedPath = '$path/v1beta';
        }
      case .anthropic:
        if (lowerPath.endsWith('/messages')) {
          normalizedPath = path;
        } else if (path.isEmpty) {
          normalizedPath = '/v1/messages';
        } else if (_genericVersionPathRegex.hasMatch(path)) {
          normalizedPath = '$path/messages';
        } else {
          normalizedPath = '$path/v1/messages';
        }
    }
    return uri.replace(path: normalizedPath).toString();
  }

  static String resolveGenerateUrl(LlmConfig config) {
    final normalized = normalizeChatEndpoint(
      config.effectiveBaseUrl,
      config.provider,
    );
    if (config.provider != .gemini) return normalized;
    final uri = Uri.parse(normalized);
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    final lowerPath = path.toLowerCase();
    if (lowerPath.contains(':generatecontent') ||
        lowerPath.contains(':streamgeneratecontent')) {
      return normalized;
    }
    final cleanModel = config.effectiveModel.replaceFirst(
      RegExp(r'^models/'),
      '',
    );
    final encodedModel = Uri.encodeComponent(cleanModel);
    return uri.replace(path: '$path/models/$encodedModel:generateContent').toString();
  }

  static String resolveModelsUrl(String rawInput, LlmProvider provider) {
    final uri = validateBaseUri(rawInput);
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    final lowerPath = path.toLowerCase();
    final String modelsPath;
    switch (provider) {
      case .openai:
        if (lowerPath.endsWith('/chat/completions')) {
          modelsPath =
              '${path.substring(0, path.length - '/chat/completions'.length)}/models';
        } else if (lowerPath.endsWith('/completions')) {
          modelsPath =
              '${path.substring(0, path.length - '/completions'.length)}/models';
        } else if (lowerPath.endsWith('/models')) {
          modelsPath = path;
        } else if (path.isEmpty) {
          modelsPath = '/v1/models';
        } else if (_genericVersionPathRegex.hasMatch(path)) {
          modelsPath = '$path/models';
        } else {
          modelsPath = '$path/v1/models';
        }
      case .gemini:
        if (lowerPath.endsWith('/models')) {
          modelsPath = path;
        } else if (lowerPath.contains('/models/')) {
          final idx = lowerPath.indexOf('/models/');
          modelsPath = '${path.substring(0, idx)}/models';
        } else if (path.isEmpty) {
          modelsPath = '/v1beta/models';
        } else if (lowerPath.endsWith('/v1beta') || lowerPath.endsWith('/v1')) {
          modelsPath = '$path/models';
        } else {
          modelsPath = '$path/v1beta/models';
        }
      case .anthropic:
        if (lowerPath.endsWith('/messages')) {
          modelsPath =
              '${path.substring(0, path.length - '/messages'.length)}/models';
        } else if (lowerPath.endsWith('/models')) {
          modelsPath = path;
        } else if (path.isEmpty) {
          modelsPath = '/v1/models';
        } else if (_genericVersionPathRegex.hasMatch(path)) {
          modelsPath = '$path/models';
        } else {
          modelsPath = '$path/v1/models';
        }
    }
    return uri.replace(path: modelsPath).toString();
  }

  static Map<String, String> buildAuthHeaders(LlmConfig config) {
    final headers = <String, String>{
      'content-type': 'application/json',
    };
    final key = config.apiKey.trim();
    if (key.isNotEmpty && !config.isApiKeyScopeValid) {
      throw const LlmException('接口地址或协议已变更，请重新确认该服务的 API Key');
    }
    switch (config.provider) {
      case .openai:
        if (key.isNotEmpty) {
          headers['authorization'] = 'Bearer $key';
        }
      case .gemini:
        if (key.isNotEmpty) {
          headers['x-goog-api-key'] = key;
        }
      case .anthropic:
        headers['anthropic-version'] = '2023-06-01';
        if (key.isNotEmpty) {
          headers['x-api-key'] = key;
        }
    }
    return headers;
  }

  static String redactSecrets(String input) {
    return input.replaceAll(_secretRedactRegex, '[REDACTED]');
  }

  static String buildPromptContext({
    required String question,
    required List<VideoSearchResult> results,
    int maxVideos = 6,
    int maxChars = 14000,
  }) {
    final buf = StringBuffer()
      ..writeln('以下是 B 站内容层检索命中的相关视频片段与时间戳：')
      ..writeln();

    final withTimestamp = results
        .where((r) => r.hits.any((h) => h.fromSec != null))
        .toList();
    final withoutTimestamp = results
        .where((r) => !r.hits.any((h) => h.fromSec != null))
        .toList();
    final prioritized = [...withTimestamp, ...withoutTimestamp];
    final limited = prioritized.take(maxVideos).toList();
    for (var i = 0; i < limited.length; i++) {
      final item = limited[i];
      final header = StringBuffer()
        ..writeln(
          '### 视频 ${i + 1}: ${redactSecrets(item.title)} [${item.bvid}]',
        )
        ..writeln('UP 主: ${redactSecrets(item.upName)}');
      if (buf.length + header.length > maxChars) break;
      buf.write(header);

      for (final hit in item.hits.take(8)) {
        final ts = hit.fromSec != null
            ? CitationParser.formatTimestamp(hit.fromSec!.round())
            : '';
        final isMultiPart =
            hit.part > 1 || (item.meta?.pages.length ?? 0) > 1;
        final partPrefix = isMultiPart ? ' P${hit.part}' : '';
        final tag = ts.isNotEmpty
            ? '[${item.bvid}$partPrefix $ts]'
            : '[${item.bvid}$partPrefix ${hit.source.label}]';
        final text = (hit.context?.isNotEmpty ?? false)
            ? hit.context!
            : hit.content;
        final line = '- $tag (${hit.source.label}): ${redactSecrets(text)}\n';
        if (buf.length + line.length > maxChars) break;
        buf.write(line);
      }
      buf.writeln();
    }

    buf
      ..writeln('用户问题: ${redactSecrets(question.trim())}')
      ..writeln('请严格基于以上片段回答；每处结论尽量附带可点击引用格式 `[BV号 mm:ss]`（多 P 视频请保留 `[BV号 P分P mm:ss]`），不要编造未出现的 BV 号或超出视频时长的时间戳。');
    return buf.toString();
  }

  static String buildSingleVideoPromptContext({
    required CachedVideoMeta meta,
    CachedVideoContent? content,
    required String question,
    int maxChars = 14000,
  }) {
    final buf = StringBuffer()
      ..writeln('以下是当前 B 站视频的内容信息：')
      ..writeln('### 视频: ${redactSecrets(meta.title)} [${meta.bvid}]');
    if (meta.upName.isNotEmpty) {
      buf.writeln('UP 主: ${redactSecrets(meta.upName)}');
    }
    if (meta.duration > 0) {
      buf.writeln(
        '时长: ${CitationParser.formatTimestamp(meta.duration)} (${meta.duration}s)',
      );
    }
    final desc = redactSecrets(meta.desc.trim());
    if (desc.isNotEmpty) {
      final truncatedDesc = desc.length > 500
          ? '${desc.substring(0, 500)}…'
          : desc;
      buf.writeln('简介: $truncatedDesc');
    }

    final summary = redactSecrets(content?.summary?.trim() ?? '');
    if (summary.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('#### 官方 AI 总结')
        ..writeln(summary);
    }

    final partNum = content?.part ?? 1;
    final isMultiPart = partNum > 1 || meta.pages.length > 1;
    final partTag = isMultiPart ? ' P$partNum' : '';

    final outlines = content?.outlines ?? const <OutlineSection>[];
    if (outlines.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('#### 章节大纲');
      for (final sec in outlines) {
        if (buf.length >= maxChars - 600) break;
        if (sec.title.trim().isNotEmpty) {
          buf.writeln('- **${redactSecrets(sec.title.trim())}**');
        }
        for (final part in sec.parts) {
          final ts = CitationParser.formatTimestamp(part.timestamp);
          final line =
              '  - [${meta.bvid}$partTag $ts] ${redactSecrets(part.content.trim())}\n';
          if (buf.length + line.length > maxChars - 400) break;
          buf.write(line);
        }
      }
    }

    final cues = content?.subtitleCues ?? const <SubtitleCue>[];
    if (cues.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('#### 字幕内容');
      final footerReserve = question.trim().isNotEmpty ? 220 : 120;
      final remainingBudget = maxChars - buf.length - footerReserve;
      if (remainingBudget > 120) {
        final rawLines = <String>[
          for (final cue in cues)
            if (cue.content.trim().isNotEmpty)
              '- [${meta.bvid}$partTag ${CitationParser.formatTimestamp(cue.from.round())}] ${redactSecrets(cue.content.trim())}',
        ];
        final rawTotalLen = rawLines.fold<int>(
          0,
          (sum, l) => sum + l.length + 1,
        );
        if (rawTotalLen <= remainingBudget) {
          for (final line in rawLines) {
            buf.writeln(line);
          }
        } else {
          // Group adjacent cues into ~20-second snippets, then sample evenly.
          final buckets = <String>[];
          double? bucketStart;
          final textBuf = StringBuffer();
          void flush() {
            if (bucketStart == null || textBuf.isEmpty) return;
            final ts = CitationParser.formatTimestamp(bucketStart!.round());
            buckets.add(
              '- [${meta.bvid}$partTag $ts] ${textBuf.toString().trim()}',
            );
            bucketStart = null;
            textBuf.clear();
          }

          for (final cue in cues) {
            final text = redactSecrets(cue.content.trim());
            if (text.isEmpty) continue;
            if (bucketStart == null) {
              bucketStart = cue.from;
            } else if (cue.from - bucketStart! >= 20) {
              flush();
              bucketStart = cue.from;
            }
            if (textBuf.isNotEmpty) textBuf.write(' ');
            textBuf.write(text);
          }
          flush();

          if (buckets.isNotEmpty) {
            final bucketsTotalLen = buckets.fold<int>(
              0,
              (sum, l) => sum + l.length + 1,
            );
            if (bucketsTotalLen <= remainingBudget) {
              for (final b in buckets) {
                buf.writeln(b);
              }
            } else {
              final avgLen = bucketsTotalLen / buckets.length;
              final estCount = (remainingBudget / avgLen)
                  .floor()
                  .clamp(1, buckets.length);
              final selected = <String>[];
              if (estCount == 1) {
                selected.add(buckets.first);
              } else {
                final usedIdx = <int>{};
                for (var i = 0; i < estCount; i++) {
                  final idx =
                      ((i * (buckets.length - 1)) / (estCount - 1)).round();
                  if (usedIdx.add(idx)) {
                    selected.add(buckets[idx]);
                  }
                }
              }
              buf.writeln('（字幕较长，已按时间轴均匀采样 ${selected.length}/${buckets.length} 段）');
              for (final line in selected) {
                if (buf.length + line.length + 1 > maxChars - footerReserve) {
                  break;
                }
                buf.writeln(line);
              }
            }
          }
        }
      }
    }

    if (question.trim().isNotEmpty) {
      buf
        ..writeln()
        ..writeln('用户问题: ${redactSecrets(question.trim())}')
        ..writeln('请严格基于以上视频内容回答；关键观点尽量附带可点击引用 `[${meta.bvid} mm:ss]`，不要编造未出现的 BV 号或超出视频时长的时间戳。');
    }
    return buf.toString();
  }

  Future<List<String>> listModels(LlmConfig config) async {
    final url = resolveModelsUrl(config.effectiveBaseUrl, config.provider);
    final res = await _dio.get<dynamic>(
      url,
      options: Options(headers: buildAuthHeaders(config)),
    );
    if (res.statusCode == null || res.statusCode! < 200 || res.statusCode! >= 300) {
      throw LlmException(_extractErrorMessage(res.statusCode, res.data));
    }
    final data = res.data;
    final models = <String>[];
    if (data is Map) {
      if ((config.provider == .openai || config.provider == .anthropic) &&
          data['data'] is List) {
        for (final item in data['data'] as List) {
          if (item is Map && item['id'] is String) {
            models.add(item['id'] as String);
          }
        }
      } else if (config.provider == .gemini && data['models'] is List) {
        for (final item in data['models'] as List) {
          if (item is Map && item['name'] is String) {
            models.add(
              (item['name'] as String).replaceFirst(RegExp(r'^models/'), ''),
            );
          }
        }
      }
    }
    models.sort();
    return models;
  }

  static List<({String role, String text})> _extractHistoryPairs(
    List<AiChatTurn> history, {
    int maxPairs = 4,
  }) {
    final pairs = <List<({String role, String text})>>[];
    String? pendingUser;
    for (final turn in history) {
      if (turn.isError) {
        pendingUser = null;
        continue;
      }
      final text = turn.content.trim();
      if (text.isEmpty) {
        if (turn.isUser) pendingUser = null;
        continue;
      }
      if (turn.isUser) {
        pendingUser = redactSecrets(text);
      } else if (pendingUser != null) {
        pairs.add([
          (role: 'user', text: pendingUser),
          (role: 'assistant', text: redactSecrets(text)),
        ]);
        pendingUser = null;
      }
    }
    final trimmedPairs = pairs.length > maxPairs
        ? pairs.sublist(pairs.length - maxPairs)
        : pairs;
    return [for (final p in trimmedPairs) ...p];
  }

  Future<String> ask({
    required LlmConfig config,
    required String question,
    List<VideoSearchResult> results = const [],
    List<AiChatTurn> history = const [],
    String? contextOverride,
    CancelToken? cancelToken,
  }) async {
    final cleanQuestion = question.trim();
    if (cleanQuestion.isEmpty) {
      throw const LlmException('请输入要提问的内容');
    }
    final hasContextOverride = contextOverride?.trim().isNotEmpty ?? false;
    if (!hasContextOverride && results.isEmpty) {
      throw const LlmException('当前没有可送入模型分析的检索结果');
    }

    final url = resolveGenerateUrl(config);
    final priorTurns = _extractHistoryPairs(history);
    const systemPrompt =
        '你是 B 站视频内容检索助手。请使用简洁、结构化的中文回答问题，并在关键观点后附上 `[BV号 mm:ss]` 引用。';

    final turns = <({String role, String text})>[];
    if (priorTurns.isEmpty) {
      final prompt = hasContextOverride
          ? '${contextOverride!.trim()}\n\n用户问题: ${redactSecrets(cleanQuestion)}\n请严格基于以上视频内容回答；关键观点尽量附带可点击引用 `[BV号 mm:ss]`，不要编造未出现的 BV 号或超出视频时长的时间戳。'
          : buildPromptContext(question: cleanQuestion, results: results);
      turns.add((role: 'user', text: prompt));
    } else {
      final firstUserText = priorTurns.first.text;
      final groundingPrompt = hasContextOverride
          ? '${contextOverride!.trim()}\n\n用户问题: $firstUserText\n请严格基于以上视频内容回答；关键观点尽量附带可点击引用 `[BV号 mm:ss]`，不要编造未出现的 BV 号或超出视频时长的时间戳。'
          : buildPromptContext(question: firstUserText, results: results);
      turns
        ..add((role: 'user', text: groundingPrompt))
        ..addAll(priorTurns.skip(1))
        ..add((
          role: 'user',
          text:
              '用户追问: ${redactSecrets(cleanQuestion)}\n请继续严格基于上述视频片段回答，并在关键观点后保留可点击引用 `[BV号 mm:ss]`。',
        ));
    }

    final Map<String, dynamic> body = switch (config.provider) {
      .openai => {
        'model': config.effectiveModel,
        'messages': [
          {'role': 'system', 'content': systemPrompt},
          for (final t in turns) {'role': t.role, 'content': t.text},
        ],
        'temperature': 0.3,
      },
      .gemini => {
        'system_instruction': {
          'parts': [
            {'text': systemPrompt},
          ],
        },
        'contents': [
          for (final t in turns)
            {
              'role': t.role == 'assistant' ? 'model' : 'user',
              'parts': [
                {'text': t.text},
              ],
            },
        ],
        'generationConfig': {
          'temperature': 0.3,
        },
      },
      .anthropic => {
        'model': config.effectiveModel,
        'max_tokens': 2048,
        'system': systemPrompt,
        'messages': [
          for (final t in turns) {'role': t.role, 'content': t.text},
        ],
        'temperature': 0.3,
      },
    };

    try {
      final res = await _dio.post<dynamic>(
        url,
        data: body,
        cancelToken: cancelToken,
        options: Options(headers: buildAuthHeaders(config)),
      );
      if (res.statusCode == null ||
          res.statusCode! < 200 ||
          res.statusCode! >= 300) {
        throw LlmException(_extractErrorMessage(res.statusCode, res.data));
      }
      final answer = _extractAnswer(config.provider, res.data);
      if (answer == null || answer.trim().isEmpty) {
        throw const LlmException('模型未返回有效文本');
      }
      return answer.trim();
    } on DioException catch (e) {
      if (e.type == .cancel) {
        throw const LlmException('已取消生成');
      }
      throw LlmException(
        _extractErrorMessage(e.response?.statusCode, e.response?.data) +
            (e.response == null ? ' (${e.message ?? e.type.name})' : ''),
      );
    }
  }

  static String? _extractAnswer(LlmProvider provider, dynamic data) {
    if (data is! Map) return null;
    switch (provider) {
      case .openai:
        final choices = data['choices'];
        if (choices is List && choices.isNotEmpty) {
          final first = choices.first;
          if (first is Map) {
            final message = first['message'];
            if (message is Map && message['content'] is String) {
              return message['content'] as String;
            }
          }
        }
        return null;
      case .gemini:
        final candidates = data['candidates'];
        if (candidates is List && candidates.isNotEmpty) {
          final first = candidates.first;
          if (first is Map && first['content'] is Map) {
            final parts = (first['content'] as Map)['parts'];
            if (parts is List) {
              final buf = StringBuffer();
              for (final part in parts) {
                if (part is Map && part['text'] is String) {
                  buf.write(part['text'] as String);
                }
              }
              return buf.toString();
            }
          }
        }
        return null;
      case .anthropic:
        final content = data['content'];
        if (content is List) {
          final buf = StringBuffer();
          for (final part in content) {
            if (part is Map && part['text'] is String) {
              buf.write(part['text'] as String);
            }
          }
          return buf.toString();
        }
        return null;
    }
  }

  static String _extractErrorMessage(int? statusCode, dynamic data) {
    if (data is Map) {
      final err = data['error'];
      if (err is Map && err['message'] is String) {
        return 'HTTP ${statusCode ?? 0}: ${err['message']}';
      }
      if (data['message'] is String) {
        return 'HTTP ${statusCode ?? 0}: ${data['message']}';
      }
    }
    return '请求失败 (HTTP ${statusCode ?? 0})';
  }
}
