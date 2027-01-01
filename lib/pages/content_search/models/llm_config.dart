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
    this.model = '',
  });

  final LlmProvider provider;
  final String baseUrl;
  final String apiKey;
  final String model;

  String get effectiveBaseUrl =>
      baseUrl.trim().isNotEmpty ? baseUrl.trim() : provider.defaultBaseUrl;

  String get effectiveModel =>
      model.trim().isNotEmpty ? model.trim() : provider.defaultModel;

  bool get isConfigured =>
      effectiveBaseUrl.isNotEmpty && effectiveModel.isNotEmpty;

  LlmConfig copyWith({
    LlmProvider? provider,
    String? baseUrl,
    String? apiKey,
    String? model,
  }) {
    return LlmConfig(
      provider: provider ?? this.provider,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
    );
  }

  static LlmConfig loadFromBox(Box<dynamic> box) {
    return LlmConfig(
      provider: LlmProvider.fromStorage(
        box.get(SettingBoxKey.contentSearchLlmProvider) as String?,
      ),
      baseUrl:
          (box.get(SettingBoxKey.contentSearchLlmBaseUrl) as String?) ?? '',
      apiKey: (box.get(SettingBoxKey.contentSearchLlmApiKey) as String?) ?? '',
      model: (box.get(SettingBoxKey.contentSearchLlmModel) as String?) ?? '',
    );
  }

  Future<void> saveToBox(Box<dynamic> box) async {
    await Future.wait([
      box.put(SettingBoxKey.contentSearchLlmProvider, provider.name),
      box.put(SettingBoxKey.contentSearchLlmBaseUrl, baseUrl.trim()),
      box.put(SettingBoxKey.contentSearchLlmApiKey, apiKey.trim()),
      box.put(SettingBoxKey.contentSearchLlmModel, model.trim()),
    ]);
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
    required this.seconds,
    required this.displayTime,
  });

  final String raw;
  final String bvid;
  final int seconds;
  final String displayTime;

  int get progressMs => seconds * 1000;
}
