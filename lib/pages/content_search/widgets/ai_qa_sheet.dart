import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/widgets/markdown_citation_view.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ContentAiQaSheet extends StatefulWidget {
  const ContentAiQaSheet({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final ContentSearchController controller;
  final VoidCallback onOpenSettings;

  @override
  State<ContentAiQaSheet> createState() => _ContentAiQaSheetState();
}

class _ContentAiQaSheetState extends State<ContentAiQaSheet> {
  final _listController = ScrollController();
  int _lastRenderedCount = 0;
  bool _lastLoading = false;

  static const _quickPrompts = <({String label, String prompt})>[
    (
      label: '综合总结命中内容',
      prompt: '请综合对比以上命中的视频片段，提炼核心结论并附上可点击的 [BV号 mm:ss] 引用。',
    ),
    (
      label: '对比观点差异',
      prompt: '请对比不同视频对这一主题的观点或方法差异，并附上 [BV号 mm:ss] 引用。',
    ),
    (
      label: '按时间线整理要点',
      prompt: '请按时间线或逻辑步骤整理以上命中的关键要点，并附上 [BV号 mm:ss] 引用。',
    ),
  ];

  @override
  void dispose() {
    _listController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listController.hasClients) return;
      _listController.animateTo(
        _listController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _submit([String? prompt]) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.controller.askAi(question: prompt);
    _scrollToBottom();
  }

  String? _precedingUserPrompt(List<AiChatTurn> messages, int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (messages[i].isUser && messages[i].content.trim().isNotEmpty) {
        return messages[i].content;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final ctrl = widget.controller;
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.48,
      maxChildSize: 0.95,
      builder: (context, sheetScrollController) {
        return Material(
          color: colorScheme.surface,
          borderRadius: const .vertical(top: .circular(18)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + viewInsetsBottom),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Obx(() {
                        final cfg = ctrl.llmConfig.value;
                        return Column(
                          crossAxisAlignment: .start,
                          children: [
                            Text(
                              'AI 综合问答',
                              maxLines: 1,
                              overflow: .ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: theme.bold,
                              ),
                            ),
                            Text(
                              '${cfg.provider.label} · ${cfg.effectiveModel}',
                              maxLines: 1,
                              overflow: .ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.outline,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                    Obx(
                      () => ctrl.aiMessages.isNotEmpty
                          ? IconButton(
                              tooltip: '清空对话',
                              icon: const Icon(
                                Icons.delete_sweep_outlined,
                                size: 20,
                              ),
                              onPressed: ctrl.clearAiChat,
                            )
                          : const SizedBox.shrink(),
                    ),
                    IconButton(
                      tooltip: '模型与账号配置',
                      icon: const Icon(Icons.settings_outlined, size: 20),
                      onPressed: widget.onOpenSettings,
                    ),
                    IconButton(
                      tooltip: '关闭',
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: .horizontal,
                  child: Row(
                    children: [
                      for (final item in _quickPrompts)
                        Padding(
                          padding: const .only(right: 6),
                          child: ActionChip(
                            visualDensity: .compact,
                            avatar: const Icon(
                              Icons.summarize_outlined,
                              size: 15,
                            ),
                            label: Text(
                              item.label,
                              style: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () => _submit(item.prompt),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Obx(() {
                    final messages = ctrl.aiMessages.toList();
                    final loading = ctrl.aiLoading.value;
                    if (messages.length != _lastRenderedCount ||
                        loading != _lastLoading) {
                      _lastRenderedCount = messages.length;
                      _lastLoading = loading;
                      _scrollToBottom();
                    }

                    if (messages.isEmpty && !loading) {
                      return ListView(
                        controller: sheetScrollController,
                        padding: const .only(top: 12),
                        children: [
                          Text(
                            '提示：模型请求使用独立干净的 Dio 实例，绝不携带 B 站 Cookie。\n'
                            '支持多轮追问与 Markdown 排版；点击回答中的 [BV号 mm:ss] 引用即可直接空降播放。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.outline,
                              height: 1.55,
                            ),
                          ),
                        ],
                      );
                    }

                    final itemCount = messages.length + (loading ? 1 : 0);
                    return ListView.builder(
                      controller: _listController,
                      padding: const .symmetric(vertical: 4),
                      itemCount: itemCount,
                      itemBuilder: (context, index) {
                        if (index >= messages.length) {
                          return _buildLoadingBubble(theme, colorScheme);
                        }
                        final turn = messages[index];
                        if (turn.isUser) {
                          return _buildUserBubble(turn, theme, colorScheme);
                        }
                        if (turn.isError) {
                          final retryPrompt = _precedingUserPrompt(
                            messages,
                            index,
                          );
                          return _buildErrorBubble(
                            turn,
                            theme,
                            colorScheme,
                            retryPrompt,
                          );
                        }
                        return _buildAssistantBubble(
                          turn,
                          theme,
                          colorScheme,
                        );
                      },
                    );
                  }),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: .end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: ctrl.aiQuestionController,
                        minLines: 1,
                        maxLines: 3,
                        textInputAction: .send,
                        onSubmitted: (_) {
                          if (!ctrl.aiLoading.value) _submit();
                        },
                        style: const TextStyle(fontSize: 13),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '继续追问或输入新问题…',
                          border: OutlineInputBorder(
                            borderRadius: .all(.circular(12)),
                          ),
                          contentPadding: .symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Obx(
                      () => ctrl.aiLoading.value
                          ? IconButton.filledTonal(
                              tooltip: '停止生成',
                              icon: const Icon(Icons.stop),
                              onPressed: ctrl.cancelAi,
                            )
                          : IconButton.filled(
                              tooltip: '发送提问',
                              icon: const Icon(Icons.send),
                              onPressed: () => _submit(),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildUserBubble(
    AiChatTurn turn,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Align(
      alignment: .centerRight,
      child: Container(
        margin: const .only(bottom: 10, left: 48),
        padding: const .symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: colorScheme.primaryContainer,
          borderRadius: const .only(
            topLeft: .circular(14),
            topRight: .circular(14),
            bottomLeft: .circular(14),
            bottomRight: .circular(4),
          ),
        ),
        child: SelectableText(
          turn.content,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 13.5,
            color: colorScheme.onPrimaryContainer,
            height: 1.4,
          ),
        ),
      ),
    );
  }

  Widget _buildAssistantBubble(
    AiChatTurn turn,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      margin: const .only(bottom: 10, right: 12),
      padding: const .fromLTRB(12, 8, 8, 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: const .only(
          topLeft: .circular(4),
          topRight: .circular(14),
          bottomLeft: .circular(14),
          bottomRight: .circular(14),
        ),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 13, color: colorScheme.primary),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'AI 回答',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.outline,
                    fontWeight: theme.bold,
                  ),
                ),
              ),
              IconButton(
                visualDensity: .compact,
                padding: .zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                tooltip: '复制回答',
                icon: Icon(
                  Icons.copy_rounded,
                  size: 15,
                  color: colorScheme.outline,
                ),
                onPressed: () => Utils.copyText(turn.content),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const .only(right: 4),
            child: MarkdownCitationView(
              markdown: turn.content,
              videoDurationsSec: widget.controller.knownVideoDurationsSec,
              videoPartDurationsSec:
                  widget.controller.knownVideoPartDurationsSec,
              onTapCitation: (seg) => widget.controller.jumpToVideo(
                bvid: seg.bvid,
                part: seg.part,
                progressMs: seg.progressMs,
              ),
              onTapUrl: PageUtils.handleWebview,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBubble(
    AiChatTurn turn,
    ThemeData theme,
    ColorScheme colorScheme,
    String? retryPrompt,
  ) {
    return Container(
      margin: const .only(bottom: 10, right: 12),
      padding: const .all(12),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: const .all(.circular(12)),
      ),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Text(
            turn.error ?? '请求失败',
            style: TextStyle(
              fontSize: 13,
              color: colorScheme.onErrorContainer,
            ),
          ),
          if (retryPrompt != null) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: .compact,
                padding: const .symmetric(horizontal: 8),
                foregroundColor: colorScheme.onErrorContainer,
              ),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('重试', style: TextStyle(fontSize: 12)),
              onPressed: () => _submit(retryPrompt),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLoadingBubble(ThemeData theme, ColorScheme colorScheme) {
    return Align(
      alignment: .centerLeft,
      child: Container(
        margin: const .only(bottom: 10),
        padding: const .symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: const .all(.circular(12)),
        ),
        child: Row(
          mainAxisSize: .min,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Text(
              '正在思考…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
