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
    }
    return uri.replace(path: modelsPath).toString();
  }

  static Map<String, String> buildAuthHeaders(LlmConfig config) {
    final headers = <String, String>{
      'content-type': 'application/json',
    };
    final key = config.apiKey.trim();
    if (key.isNotEmpty) {
      switch (config.provider) {
        case .openai:
          headers['authorization'] = 'Bearer $key';
        case .gemini:
          headers['x-goog-api-key'] = key;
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
        final tag = ts.isNotEmpty
            ? '[${item.bvid} $ts]'
            : '[${item.bvid} ${hit.source.label}]';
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
      ..writeln('请严格基于以上片段回答；每处结论尽量附带可点击引用格式 `[BV号 mm:ss]`（如 `[BV1xx411c7mD 02:15]`），不要编造未出现的 BV 号或超出视频时长的时间戳。');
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
      if (config.provider == .openai && data['data'] is List) {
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

  Future<String> ask({
    required LlmConfig config,
    required String question,
    required List<VideoSearchResult> results,
    CancelToken? cancelToken,
  }) async {
    if (question.trim().isEmpty) {
      throw const LlmException('请输入要提问的内容');
    }
    if (results.isEmpty) {
      throw const LlmException('当前没有可送入模型分析的检索结果');
    }

    final url = resolveGenerateUrl(config);
    final prompt = buildPromptContext(question: question, results: results);
    const systemPrompt =
        '你是 B 站视频内容检索助手。请使用简洁、结构化的中文回答问题，并在关键观点后附上 `[BV号 mm:ss]` 引用。';

    final Map<String, dynamic> body = switch (config.provider) {
      .openai => {
        'model': config.effectiveModel,
        'messages': [
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': prompt},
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
          {
            'role': 'user',
            'parts': [
              {'text': prompt},
            ],
          },
        ],
        'generationConfig': {
          'temperature': 0.3,
        },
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
