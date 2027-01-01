import 'package:PiliPlus/utils/storage_key.dart';
import 'package:hive_ce/hive.dart';

enum LlmProvider {
  openai('OpenAI 兼容'),
  gemini('Gemini 原生');

  const LlmProvider(this.label);
  final String label;

  String get defaultBaseUrl => switch (this) {
    .openai => 'https://api.openai.com/v1',
    .gemini => 'https://generativelanguage.googleapis.com/v1beta',
  };

  String get defaultModel => switch (this) {
    .openai => 'gpt-4o-mini',
    .gemini => 'gemini-2.5-flash',
  };

  static LlmProvider fromStorage(String? raw) {
    if (raw == 'gemini') return .gemini;
    return .openai;
  }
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
