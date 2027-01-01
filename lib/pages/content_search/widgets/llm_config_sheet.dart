import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/services/llm_service.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ContentLlmConfigSheet extends StatefulWidget {
  const ContentLlmConfigSheet({
    super.key,
    required this.controller,
  });

  final ContentSearchController controller;

  @override
  State<ContentLlmConfigSheet> createState() => _ContentLlmConfigSheetState();
}

class _ContentLlmConfigSheetState extends State<ContentLlmConfigSheet> {
  late LlmProvider _provider;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelCtrl;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.llmConfig.value;
    _provider = cfg.provider;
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

  LlmConfig _buildDraft() => LlmConfig(
    provider: _provider,
    baseUrl: _baseUrlCtrl.text.trim(),
    apiKey: _apiKeyCtrl.text.trim(),
    model: _modelCtrl.text.trim(),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final ctrl = widget.controller;

    String previewUrl;
    try {
      previewUrl = LlmService.resolveGenerateUrl(_buildDraft());
    } catch (e) {
      previewUrl = e.toString();
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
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
              Obx(() {
                final selected = ctrl.accountSelection.value;
                final accounts = ctrl.loggedInAccounts;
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
                      onSelected: (_) => ctrl.setAccountSelection(
                        const ContentFetchAccountSelection.main(),
                      ),
                    ),
                    for (final acc in accounts)
                      if (acc.mid != Accounts.main.mid)
                        ChoiceChip(
                          label: Text(
                            '小号 ${acc.mid}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected:
                              selected.mode == .specific &&
                              selected.mid == acc.mid,
                          onSelected: (_) => ctrl.setAccountSelection(
                            ContentFetchAccountSelection.specific(acc.mid),
                          ),
                        ),
                    ChoiceChip(
                      label: const Text(
                        '匿名模式',
                        style: TextStyle(fontSize: 12),
                      ),
                      selected: selected.mode == .anonymous,
                      onSelected: (_) => ctrl.setAccountSelection(
                        const ContentFetchAccountSelection.anonymous(),
                      ),
                    ),
                  ],
                );
              }),
              const Divider(height: 24),
              Text(
                'AI 模型配置（保存于设置项）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: theme.bold,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: LlmProvider.values
                    .map(
                      (p) => ChoiceChip(
                        label: Text(p.label),
                        selected: _provider == p,
                        onSelected: (_) => setState(() => _provider = p),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _baseUrlCtrl,
                onChanged: (_) => setState(() {}),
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
              Row(
                children: [
                  Expanded(
                    child: Obx(
                      () => OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const .symmetric(horizontal: 10),
                        ),
                        icon: ctrl.isFetchingModels.value
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cloud_sync_outlined, size: 16),
                        label: const Text(
                          '测试/拉取模型',
                          maxLines: 1,
                          overflow: .ellipsis,
                        ),
                        onPressed: ctrl.isFetchingModels.value
                            ? null
                            : () => ctrl.fetchModelsFor(_buildDraft()),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.save_outlined, size: 16),
                      label: const Text('保存配置'),
                      onPressed: () async {
                        await ctrl.saveLlmConfig(_buildDraft());
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ),
                ],
              ),
              Obx(() {
                final models = ctrl.availableModels;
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
                            onPressed: () =>
                                setState(() => _modelCtrl.text = m),
                          ),
                        )
                        .toList(),
                  ),
                );
              }),
              const Divider(height: 24),
              Text(
                '本地缓存（Meta 7 天 / 正文 30 天 / 负缓存 24 小时）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: theme.bold,
                ),
              ),
              const SizedBox(height: 6),
              Obx(() {
                final stats = ctrl.cacheStats.value;
                final kb = (stats.approxBytes / 1024).toStringAsFixed(1);
                return Text(
                  '视频详情: ${stats.metaCount} 条 · 字幕/总结: ${stats.contentCount} 条 · 约 $kb KB',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.outline,
                  ),
                );
              }),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                      label: const Text('清理过期缓存'),
                      onPressed: ctrl.pruneCache,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('清空全部缓存'),
                      onPressed: ctrl.clearCache,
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
