import 'package:PiliPlus/common/widgets/gesture/tap_gesture_recognizer.dart';
import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ContentAiQaSheet extends StatelessWidget {
  const ContentAiQaSheet({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final ContentSearchController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        return Material(
          color: colorScheme.surface,
          borderRadius: const .vertical(top: .circular(18)),
          child: Padding(
            padding: const .fromLTRB(16, 12, 16, 16),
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
                      child: Obx(
                        () => Text(
                          'AI 综合问答 (${controller.llmConfig.value.provider.label})',
                          maxLines: 1,
                          overflow: .ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: theme.bold,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '模型与账号配置',
                      icon: const Icon(Icons.settings_outlined, size: 20),
                      onPressed: onOpenSettings,
                    ),
                    IconButton(
                      tooltip: '关闭',
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    ActionChip(
                      visualDensity: .compact,
                      avatar: const Icon(Icons.summarize_outlined, size: 15),
                      label: const Text(
                        '综合总结命中内容',
                        style: TextStyle(fontSize: 12),
                      ),
                      onPressed: () => controller.askAi(
                        question: '请综合对比以上命中的视频片段，提炼核心结论并附上可点击的 [BV号 mm:ss] 引用。',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller.aiQuestionController,
                        minLines: 1,
                        maxLines: 3,
                        style: const TextStyle(fontSize: 13),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '基于当前命中的 Top 片段提问…',
                          border: OutlineInputBorder(
                            borderRadius: .all(.circular(10)),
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
                      () => controller.aiLoading.value
                          ? IconButton.filledTonal(
                              tooltip: '停止生成',
                              icon: const Icon(Icons.stop),
                              onPressed: controller.cancelAi,
                            )
                          : IconButton.filled(
                              tooltip: '发送提问',
                              icon: const Icon(Icons.send),
                              onPressed: controller.askAi,
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollController,
                    child: Obx(() {
                      if (controller.aiLoading.value) {
                        return const Padding(
                          padding: .symmetric(vertical: 32),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      if (controller.aiError.value.isNotEmpty) {
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            color: colorScheme.errorContainer,
                            borderRadius: const .all(.circular(10)),
                          ),
                          child: Padding(
                            padding: const .all(12),
                            child: Text(
                              controller.aiError.value,
                              style: TextStyle(
                                color: colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        );
                      }
                      final answer = controller.aiAnswer.value;
                      if (answer.isEmpty) {
                        return Text(
                          '提示：模型请求使用独立干净的 Dio 实例，绝不携带 B 站 Cookie。点击回答中的 [BV号 mm:ss] 引用即可直接空降播放。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.outline,
                            height: 1.5,
                          ),
                        );
                      }
                      final segments = CitationParser.parse(
                        answer,
                        videoDurationsSec: controller.knownVideoDurationsSec,
                      );
                      return SelectableText.rich(
                        TextSpan(
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.6,
                            color: colorScheme.onSurface,
                          ),
                          children: segments.map((seg) {
                            return switch (seg) {
                              CitationTextSegment(:final text) => TextSpan(
                                text: text,
                              ),
                              CitationLinkSegment() => TextSpan(
                                text: seg.raw,
                                style: TextStyle(
                                  color: colorScheme.primary,
                                  fontWeight: theme.bold,
                                  decoration: .underline,
                                  decorationColor: colorScheme.primary
                                      .withValues(alpha: 0.45),
                                ),
                                recognizer: NoDeadlineTapGestureRecognizer()
                                  ..onTap = () {
                                    controller.jumpToVideo(
                                      bvid: seg.bvid,
                                      progressMs: seg.progressMs,
                                    );
                                  },
                              ),
                            };
                          }).toList(),
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
