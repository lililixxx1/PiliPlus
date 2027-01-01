import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:hive_ce/hive.dart';

enum LlmProvider {
  openai('OpenAI 兼容'),
  gemini('Gemini 原生'),
  anthropic('Anthropic 原生');

  const LlmProvider(this.label);
  final String label;

  String get defaultBaseUrl => switch (this) {
    .openai => 'https://api.openai.com/v1',
    .gemini => 'https://generativelanguage.googleapis.com/v1beta',
    .anthropic => 'https://api.anthropic.com/v1',
  };

  String get defaultModel => switch (this) {
    .openai => 'gpt-4o-mini',
    .gemini => 'gemini-2.5-flash',
    .anthropic => 'claude-sonnet-4-5',
  };

  static LlmProvider fromStorage(String? raw) => switch (raw) {
    'gemini' => .gemini,
    'anthropic' => .anthropic,
    _ => .openai,
  };
}

class LlmPreset {
  const LlmPreset({
    required this.name,
    required this.provider,
    required this.baseUrl,
    required this.model,
  });

  final String name;
  final LlmProvider provider;
  final String baseUrl;
  final String model;
}

const List<LlmPreset> kLlmPresets = [
  LlmPreset(
    name: 'DeepSeek',
    provider: .openai,
    baseUrl: 'https://api.deepseek.com',
    model: 'deepseek-chat',
  ),
  LlmPreset(
    name: 'OpenAI',
    provider: .openai,
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
  ),
  LlmPreset(
    name: 'Gemini',
    provider: .gemini,
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    model: 'gemini-2.5-flash',
  ),
  LlmPreset(
    name: 'Claude',
    provider: .anthropic,
    baseUrl: 'https://api.anthropic.com/v1',
    model: 'claude-sonnet-4-5',
  ),
  LlmPreset(
    name: 'Ollama 本地',
    provider: .openai,
    baseUrl: 'http://127.0.0.1:11434/v1',
    model: 'qwen2.5:7b',
  ),
];

enum AiChatRole { user, assistant }

class AiChatTurn {
  const AiChatTurn({
    required this.role,
    required this.content,
    this.error,
    required this.createdAtMs,
  });

  final AiChatRole role;
  final String content;
  final String? error;
  final int createdAtMs;

  bool get isUser => role == .user;
  bool get isError => error != null && error!.isNotEmpty;
}

class LlmConfig {
  const LlmConfig({
    this.provider = .openai,
    this.baseUrl = '',
    this.apiKey = '',
    this.apiKeyScope,
    this.model = '',
  });

  final LlmProvider provider;
  final String baseUrl;
  final String apiKey;
  final String? apiKeyScope;
  final String model;

  String get effectiveBaseUrl =>
      baseUrl.trim().isNotEmpty ? baseUrl.trim() : provider.defaultBaseUrl;

  String get effectiveModel =>
      model.trim().isNotEmpty ? model.trim() : provider.defaultModel;

  bool get isConfigured =>
      effectiveBaseUrl.isNotEmpty && effectiveModel.isNotEmpty;

  String get currentScopeKey =>
      credentialScopeKey(provider, effectiveBaseUrl);

  bool get isApiKeyScopeValid =>
      apiKey.trim().isEmpty ||
      apiKeyScope == null ||
      apiKeyScope == currentScopeKey;

  bool hasSameServiceTarget(LlmConfig other) {
    final normA = effectiveBaseUrl
        .trim()
        .replaceFirst(RegExp(r'#$'), '')
        .replaceFirst(RegExp(r'/+$'), '')
        .toLowerCase();
    final normB = other.effectiveBaseUrl
        .trim()
        .replaceFirst(RegExp(r'#$'), '')
        .replaceFirst(RegExp(r'/+$'), '')
        .toLowerCase();
    return provider == other.provider &&
        currentScopeKey == other.currentScopeKey &&
        normA == normB;
  }

  static String credentialScopeKey(LlmProvider provider, String rawBaseUrl) {
    var candidate = rawBaseUrl.trim();
    if (candidate.isEmpty) {
      candidate = provider.defaultBaseUrl;
    }
    if (candidate.endsWith('#')) {
      candidate = candidate.substring(0, candidate.length - 1).trimRight();
    }
    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return '';
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final port = uri.hasPort ? uri.port : (scheme == 'https' ? 443 : 80);
    return '${provider.name}|$scheme://$host:$port';
  }

  static String secretStorageKey(String scopeKey) => 'llm_key:$scopeKey';

  static Box<String>? _resolveSecretBox(Box<String>? secretBox) {
    if (secretBox != null) return secretBox;
    try {
      return GStorage.contentSearchSecrets;
    } catch (_) {
      return null;
    }
  }

  static Future<void> migrateLegacyApiKey(
    Box<dynamic> settingBox,
    Box<String> secretBox,
  ) async {
    if (!settingBox.containsKey(SettingBoxKey.contentSearchLlmApiKey)) {
      return;
    }
    final legacy =
        (settingBox.get(SettingBoxKey.contentSearchLlmApiKey) as String?)
            ?.trim() ??
        '';
    if (legacy.isNotEmpty) {
      final provider = LlmProvider.fromStorage(
        settingBox.get(SettingBoxKey.contentSearchLlmProvider) as String?,
      );
      final baseUrl =
          (settingBox.get(SettingBoxKey.contentSearchLlmBaseUrl) as String?) ??
          '';
      final effectiveUrl =
          baseUrl.trim().isNotEmpty ? baseUrl.trim() : provider.defaultBaseUrl;
      final scopeKey = credentialScopeKey(provider, effectiveUrl);
      if (scopeKey.isNotEmpty) {
        final existing = secretBox.get(secretStorageKey(scopeKey))?.trim() ?? '';
        if (existing.isEmpty) {
          await secretBox.put(secretStorageKey(scopeKey), legacy);
        }
      }
    }
    await settingBox.delete(SettingBoxKey.contentSearchLlmApiKey);
  }

  static String loadApiKeyForScope(
    Box<String>? secretBox,
    LlmProvider provider,
    String rawBaseUrl,
  ) {
    final secrets = _resolveSecretBox(secretBox);
    if (secrets == null) return '';
    final effectiveUrl = rawBaseUrl.trim().isNotEmpty
        ? rawBaseUrl.trim()
        : provider.defaultBaseUrl;
    final scopeKey = credentialScopeKey(provider, effectiveUrl);
    if (scopeKey.isEmpty) return '';
    return secrets.get(secretStorageKey(scopeKey))?.trim() ?? '';
  }

  static Future<void> saveApiKeyForScope(
    Box<String>? secretBox,
    LlmProvider provider,
    String rawBaseUrl,
    String apiKey,
  ) async {
    final secrets = _resolveSecretBox(secretBox);
    if (secrets == null) return;
    final effectiveUrl = rawBaseUrl.trim().isNotEmpty
        ? rawBaseUrl.trim()
        : provider.defaultBaseUrl;
    final scopeKey = credentialScopeKey(provider, effectiveUrl);
    if (scopeKey.isEmpty) return;
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      await secrets.delete(secretStorageKey(scopeKey));
    } else {
      await secrets.put(secretStorageKey(scopeKey), trimmed);
    }
  }

  LlmConfig copyWith({
    LlmProvider? provider,
    String? baseUrl,
    String? apiKey,
    String? apiKeyScope,
    String? model,
  }) {
    return LlmConfig(
      provider: provider ?? this.provider,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      apiKeyScope: apiKeyScope ?? this.apiKeyScope,
      model: model ?? this.model,
    );
  }

  static LlmConfig loadFromBox(
    Box<dynamic> box, {
    Box<String>? secretBox,
  }) {
    final provider = LlmProvider.fromStorage(
      box.get(SettingBoxKey.contentSearchLlmProvider) as String?,
    );
    final baseUrl =
        (box.get(SettingBoxKey.contentSearchLlmBaseUrl) as String?) ?? '';
    final model =
        (box.get(SettingBoxKey.contentSearchLlmModel) as String?) ?? '';
    final effectiveUrl =
        baseUrl.trim().isNotEmpty ? baseUrl.trim() : provider.defaultBaseUrl;
    final scopeKey = credentialScopeKey(provider, effectiveUrl);

    final secrets = _resolveSecretBox(secretBox);
    var apiKey = scopeKey.isNotEmpty
        ? (secrets?.get(secretStorageKey(scopeKey))?.trim() ?? '')
        : '';
    if (apiKey.isEmpty) {
      final legacy =
          (box.get(SettingBoxKey.contentSearchLlmApiKey) as String?)?.trim() ??
          '';
      if (legacy.isNotEmpty) {
        apiKey = legacy;
      }
    }

    return LlmConfig(
      provider: provider,
      baseUrl: baseUrl,
      apiKey: apiKey,
      apiKeyScope: scopeKey.isNotEmpty ? scopeKey : null,
      model: model,
    );
  }

  Future<void> saveToBox(
    Box<dynamic> box, {
    Box<String>? secretBox,
  }) async {
    await Future.wait([
      box.put(SettingBoxKey.contentSearchLlmProvider, provider.name),
      box.put(SettingBoxKey.contentSearchLlmBaseUrl, baseUrl.trim()),
      box.put(SettingBoxKey.contentSearchLlmModel, model.trim()),
      box.delete(SettingBoxKey.contentSearchLlmApiKey),
    ]);
    await saveApiKeyForScope(secretBox, provider, effectiveBaseUrl, apiKey);
  }
}

sealed class CitationSegment {
  const CitationSegment();
}

final class CitationTextSegment extends CitationSegment {
  const CitationTextSegment(this.text);
  final String text;
}

final class CitationLinkSegment extends CitationSegment {
  const CitationLinkSegment({
    required this.raw,
    required this.bvid,
    this.part,
    required this.seconds,
    required this.displayTime,
  });

  final String raw;
  final String bvid;
  final int? part;
  final int seconds;
  final String displayTime;

  int get progressMs => seconds * 1000;
}
