import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_cache.dart';
import 'package:PiliPlus/pages/content_search/services/llm_service.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ContentLlmConfigSheet extends StatefulWidget {
  const ContentLlmConfigSheet({
    super.key,
    this.controller,
    this.onConfigSaved,
    this.onAccountChanged,
  });

  final ContentSearchController? controller;
  final ValueChanged<LlmConfig>? onConfigSaved;
  final ValueChanged<ContentFetchAccountSelection>? onAccountChanged;

  @override
  State<ContentLlmConfigSheet> createState() => _ContentLlmConfigSheetState();
}

class _ContentLlmConfigSheetState extends State<ContentLlmConfigSheet> {
  late LlmProvider _provider;
  late String _activeScopeKey;
  final Map<String, String> _draftKeysByScope = {};
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelCtrl;
  bool _obscureKey = true;

  // Standalone state used when [widget.controller] is null (e.g. opened from video page).
  ContentSearchCache? _localCache;
  LlmService? _localLlmService;
  ContentFetchAccountSelection _localAccount =
      const ContentFetchAccountSelection.main();
  CacheStats _localCacheStats = const CacheStats(
    metaCount: 0,
    contentCount: 0,
    approxBytes: 0,
  );
  bool _localFetchingModels = false;
  List<String> _localModels = const [];

  @override
  void initState() {
    super.initState();
    final ctrl = widget.controller;
    final LlmConfig cfg;
    if (ctrl != null) {
      cfg = ctrl.llmConfig.value;
    } else {
      _localCache = ContentSearchCache();
      _localLlmService = LlmService();
      cfg = LlmConfig.loadFromBox(GStorage.setting);
      final savedAccount =
          GStorage.setting.get(SettingBoxKey.contentSearchAccountMid)
              as String?;
      _localAccount = ContentFetchAccountSelection.fromStorageValue(
        savedAccount,
      );
      _refreshLocalCacheStats();
    }
    _provider = cfg.provider;
    _activeScopeKey = cfg.currentScopeKey;
    if (_activeScopeKey.isNotEmpty) {
      _draftKeysByScope[_activeScopeKey] = cfg.apiKey.trim();
    }
    _baseUrlCtrl = TextEditingController(text: cfg.baseUrl);
    _apiKeyCtrl = TextEditingController(text: cfg.apiKey);
    _modelCtrl = TextEditingController(text: cfg.model);
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  void _refreshLocalCacheStats() {
    try {
      final stats = _localCache?.getStats();
      if (stats != null) {
        _localCacheStats = stats;
      }
    } catch (_) {}
  }

  LlmConfig _buildDraft() {
    final effectiveBase = _baseUrlCtrl.text.trim();
    final scopeKey = LlmConfig.credentialScopeKey(_provider, effectiveBase);
    return LlmConfig(
      provider: _provider,
      baseUrl: effectiveBase,
      apiKey: _apiKeyCtrl.text.trim(),
      apiKeyScope: scopeKey.isNotEmpty ? scopeKey : null,
      model: _modelCtrl.text.trim(),
    );
  }

  String _normUrl(String raw) =>
      raw.trim().toLowerCase().replaceFirst(RegExp(r'/+$'), '');

  bool _isPresetSelected(LlmPreset preset) {
    return _provider == preset.provider &&
        _normUrl(_baseUrlCtrl.text) == _normUrl(preset.baseUrl);
  }

  void _onTargetChanged(
    LlmProvider nextProvider, {
    String? nextBaseUrl,
    String? nextModel,
  }) {
    setState(() {
      if (_activeScopeKey.isNotEmpty) {
        _draftKeysByScope[_activeScopeKey] = _apiKeyCtrl.text.trim();
      }
      _provider = nextProvider;
      if (nextBaseUrl != null) {
        _baseUrlCtrl.text = nextBaseUrl;
      }
      if (nextModel != null) {
        _modelCtrl.text = nextModel;
      }
      final nextScope = LlmConfig.credentialScopeKey(
        _provider,
        _baseUrlCtrl.text,
      );
      if (nextScope != _activeScopeKey) {
        _activeScopeKey = nextScope;
        if (nextScope.isEmpty) {
          _apiKeyCtrl.text = '';
        } else {
          _apiKeyCtrl.text =
              _draftKeysByScope[nextScope] ??
              LlmConfig.loadApiKeyForScope(
                GStorage.contentSearchSecrets,
                _provider,
                _baseUrlCtrl.text,
              );
        }
      }
    });
  }

  void _applyPreset(LlmPreset preset) {
    _onTargetChanged(
      preset.provider,
      nextBaseUrl: preset.baseUrl,
      nextModel: preset.model,
    );
  }

  Future<void> _setAccount(ContentFetchAccountSelection selection) async {
    final ctrl = widget.controller;
    if (ctrl != null) {
      await ctrl.setAccountSelection(selection);
    } else {
      setState(() => _localAccount = selection);
      await GStorage.setting.put(
        SettingBoxKey.contentSearchAccountMid,
        selection.toStorageValue(),
      );
    }
    widget.onAccountChanged?.call(selection);
  }

  Future<void> _fetchModels() async {
    final draft = _buildDraft();
    final ctrl = widget.controller;
    if (ctrl != null) {
      await ctrl.fetchModelsFor(draft);
      return;
    }
    if (_localFetchingModels) return;
    setState(() => _localFetchingModels = true);
    try {
      final list = await _localLlmService!.listModels(draft);
      if (mounted) {
        setState(() => _localModels = list);
      }
      SmartDialog.showToast(
        list.isEmpty ? '连接成功，未返回模型列表' : '已获取 ${list.length} 个模型',
      );
    } catch (e) {
      SmartDialog.showToast('获取模型失败: $e');
    } finally {
      if (mounted) {
        setState(() => _localFetchingModels = false);
      }
    }
  }

  Future<void> _saveConfig() async {
    final draft = _buildDraft();
    final ctrl = widget.controller;
    if (ctrl != null) {
      await ctrl.saveLlmConfig(draft);
    } else {
      await draft.saveToBox(
        GStorage.setting,
        secretBox: GStorage.contentSearchSecrets,
      );
      SmartDialog.showToast('已保存 AI 配置');
    }
    widget.onConfigSaved?.call(draft);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pruneCache() async {
    final ctrl = widget.controller;
    if (ctrl != null) {
      await ctrl.pruneCache();
      return;
    }
    final removed = await _localCache!.pruneExpired();
    if (mounted) {
      setState(_refreshLocalCacheStats);
    }
    SmartDialog.showToast('已清理 $removed 条过期或损坏缓存');
  }

  Future<void> _clearCache() async {
    final ctrl = widget.controller;
    if (ctrl != null) {
      await ctrl.clearCache();
      return;
    }
    await _localCache!.clearAll();
    if (mounted) {
      setState(_refreshLocalCacheStats);
    }
    SmartDialog.showToast('已清空全部内容层缓存');
  }

  Widget _buildAccountChips() {
    final ctrl = widget.controller;
    Widget buildChips(ContentFetchAccountSelection selected) {
      final accounts = ctrl != null
          ? ctrl.loggedInAccounts
          : Accounts.account.values.toList();
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          ChoiceChip(
            label: Text(
              Accounts.main.isLogin
                  ? '主账号 (${Accounts.main.mid})'
                  : '主账号',
              style: const TextStyle(fontSize: 12),
            ),
            selected: selected.mode == .main,
            onSelected: (_) =>
                _setAccount(const ContentFetchAccountSelection.main()),
          ),
          for (final acc in accounts)
            if (acc.mid != Accounts.main.mid)
              ChoiceChip(
                label: Text(
                  '小号 ${acc.mid}',
                  style: const TextStyle(fontSize: 12),
                ),
                selected:
                    selected.mode == .specific && selected.mid == acc.mid,
                onSelected: (_) => _setAccount(
                  ContentFetchAccountSelection.specific(acc.mid),
                ),
              ),
          ChoiceChip(
            label: const Text(
              '匿名模式',
              style: TextStyle(fontSize: 12),
            ),
            selected: selected.mode == .anonymous,
            onSelected: (_) =>
                _setAccount(const ContentFetchAccountSelection.anonymous()),
          ),
        ],
      );
    }

    if (ctrl != null) {
      return Obx(() => buildChips(ctrl.accountSelection.value));
    }
    return buildChips(_localAccount);
  }

  Widget _buildActionRow() {
    final ctrl = widget.controller;
    Widget buildFetchButton(bool fetching) => OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: const .symmetric(horizontal: 10),
      ),
      icon: fetching
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.cloud_sync_outlined, size: 16),
      label: const Text(
        '测试/拉取模型',
        maxLines: 1,
        overflow: .ellipsis,
      ),
      onPressed: fetching ? null : _fetchModels,
    );

    return Row(
      children: [
        Expanded(
          child: ctrl != null
              ? Obx(() => buildFetchButton(ctrl.isFetchingModels.value))
              : buildFetchButton(_localFetchingModels),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.icon(
            icon: const Icon(Icons.save_outlined, size: 16),
            label: const Text('保存配置'),
            onPressed: _saveConfig,
          ),
        ),
      ],
    );
  }

  Widget _buildModelChips() {
    Widget buildWrap(List<String> models) {
      if (models.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const .only(top: 8),
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          children: models
              .take(12)
              .map(
                (m) => ActionChip(
                  visualDensity: .compact,
                  label: Text(
                    m,
                    style: const TextStyle(fontSize: 11),
                  ),
                  onPressed: () => setState(() => _modelCtrl.text = m),
                ),
              )
              .toList(),
        ),
      );
    }

    final ctrl = widget.controller;
    if (ctrl != null) {
      return Obx(() => buildWrap(ctrl.availableModels));
    }
    return buildWrap(_localModels);
  }

  Widget _buildCacheStatsText(ThemeData theme, ColorScheme colorScheme) {
    Widget buildText(CacheStats stats) {
      final kb = (stats.approxBytes / 1024).toStringAsFixed(1);
      return Text(
        '视频详情: ${stats.metaCount} 条 · 字幕/总结: ${stats.contentCount} 条 · 约 $kb KB',
        style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.outline),
      );
    }

    final ctrl = widget.controller;
    if (ctrl != null) {
      return Obx(() => buildText(ctrl.cacheStats.value));
    }
    return buildText(_localCacheStats);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    String previewUrl;
    try {
      previewUrl = LlmService.resolveGenerateUrl(_buildDraft());
    } catch (e) {
      previewUrl = e.toString();
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        return Material(
          color: colorScheme.surface,
          borderRadius: const .vertical(top: .circular(18)),
          child: ListView(
            controller: scrollController,
            padding: const .fromLTRB(16, 12, 16, 24),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '内容搜索设置',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: theme.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '内容抓取账号（不轮换，仅隔离保护主号）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: theme.bold,
                ),
              ),
              const SizedBox(height: 6),
              _buildAccountChips(),
              const Divider(height: 24),
              Text(
                'AI 模型配置（保存于设置项）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: theme.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '快捷预设（各服务地址独立保存密钥，切换协议/地址/端口时不会复用旧密钥）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.outline,
                  fontSize: 11.5,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: kLlmPresets
                    .map(
                      (preset) => ChoiceChip(
                        visualDensity: .compact,
                        label: Text(
                          preset.name,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: _isPresetSelected(preset),
                        onSelected: (_) => _applyPreset(preset),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 10),
              Text(
                '接口协议',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.outline,
                  fontSize: 11.5,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: LlmProvider.values
                    .map(
                      (p) => ChoiceChip(
                        visualDensity: .compact,
                        label: Text(
                          p.label,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: _provider == p,
                        onSelected: (_) => _onTargetChanged(p),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _baseUrlCtrl,
                onChanged: (_) => _onTargetChanged(_provider),
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'Base URL',
                  hintText: _provider.defaultBaseUrl,
                  helperText: '公网须 HTTPS；本机/局域网/Tailscale 支持 HTTP；末尾加 # 强制原样使用',
                  helperMaxLines: 2,
                  border: const OutlineInputBorder(
                    borderRadius: .all(.circular(8)),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '请求端点预览: $previewUrl',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.outline,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _apiKeyCtrl,
                obscureText: _obscureKey,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'API Key（本地模型可留空）',
                  border: const OutlineInputBorder(
                    borderRadius: .all(.circular(8)),
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureKey ? Icons.visibility_off : Icons.visibility,
                      size: 18,
                    ),
                    onPressed: () =>
                        setState(() => _obscureKey = !_obscureKey),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _modelCtrl,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '模型名称',
                  hintText: _provider.defaultModel,
                  border: const OutlineInputBorder(
                    borderRadius: .all(.circular(8)),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _buildActionRow(),
              _buildModelChips(),
              const Divider(height: 24),
              Text(
                '本地缓存（Meta 7 天 / 正文 30 天 / 负缓存 24 小时）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: theme.bold,
                ),
              ),
              const SizedBox(height: 6),
              _buildCacheStatsText(theme, colorScheme),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                      label: const Text('清理过期缓存'),
                      onPressed: _pruneCache,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('清空全部缓存'),
                      onPressed: _clearCache,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
