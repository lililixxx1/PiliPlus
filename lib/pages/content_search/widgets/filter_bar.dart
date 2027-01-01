import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ContentSearchFilterBar extends StatelessWidget {
  const ContentSearchFilterBar({
    super.key,
    required this.controller,
  });

  final ContentSearchController controller;

  static const Set<ContentSearchScope> _cacheSupportedScopes = {
    .all,
    .up,
    .bvids,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: theme.dividerColor.withValues(alpha: 0.12),
          ),
        ),
      ),
      child: Padding(
        padding: const .fromLTRB(12, 8, 12, 8),
        child: Obx(() {
          final isCacheOnly = controller.cacheOnly.value;
          final currentScope = controller.scope.value;
          return Column(
            crossAxisAlignment: .start,
            children: [
              // Candidate pool scope chips.
              SingleChildScrollView(
                scrollDirection: .horizontal,
                child: Row(
                  children: ContentSearchScope.values
                      .map((s) {
                        final supported =
                            !isCacheOnly || _cacheSupportedScopes.contains(s);
                        final label = isCacheOnly && s == .all
                            ? '全部本机缓存'
                            : s.label;
                        return Padding(
                          padding: const .only(right: 6),
                          child: ChoiceChip(
                            label: Text(
                              label,
                              style: const TextStyle(fontSize: 12),
                            ),
                            visualDensity: .compact,
                            selected: currentScope == s,
                            onSelected: supported
                                ? (_) => controller.selectScope(s)
                                : null,
                          ),
                        );
                      })
                      .toList(),
                ),
              ),
              if (currentScope.needsTarget &&
                  (!isCacheOnly || _cacheSupportedScopes.contains(currentScope))) ...[
                const SizedBox(height: 8),
                _buildScopeTargetField(context),
              ],
              const SizedBox(height: 6),
              // Source chips + quick toggles.
              SingleChildScrollView(
                scrollDirection: .horizontal,
                child: Row(
                  children: [
                    FilterChip(
                      label: const Text(
                        '仅缓存',
                        style: TextStyle(fontSize: 12),
                      ),
                      avatar: const Icon(Icons.offline_bolt_outlined, size: 15),
                      visualDensity: .compact,
                      selected: isCacheOnly,
                      onSelected: (v) {
                        controller.cacheOnly.value = v;
                        if (v &&
                            !_cacheSupportedScopes.contains(
                              controller.scope.value,
                            )) {
                          controller.selectScope(.all);
                        }
                      },
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: const Text(
                        '正则',
                        style: TextStyle(fontSize: 12),
                      ),
                      visualDensity: .compact,
                      selected: controller.isRegex.value,
                      onSelected: (v) => controller.isRegex.value = v,
                    ),
                    const SizedBox(width: 8),
                    for (final src in ContentSource.values)
                      Padding(
                        padding: const .only(right: 6),
                        child: FilterChip(
                          label: Text(
                            src.label,
                            style: const TextStyle(fontSize: 12),
                          ),
                          visualDensity: .compact,
                          selected: controller.sources.contains(src),
                          onSelected: (_) => controller.toggleSource(src),
                        ),
                      ),
                    ActionChip(
                      avatar: Icon(
                        controller.showAdvanced.value
                            ? Icons.expand_less
                            : Icons.tune,
                        size: 16,
                      ),
                      label: const Text(
                        '高级',
                        style: TextStyle(fontSize: 12),
                      ),
                      visualDensity: .compact,
                      onPressed: controller.showAdvanced.toggle,
                    ),
                  ],
                ),
              ),
              if (controller.showAdvanced.value) ...[
                const SizedBox(height: 8),
                _buildAdvancedPanel(context),
              ],
            ],
          );
        }),
      ),
    );
  }

  Widget _buildScopeTargetField(BuildContext context) {
    final currentScope = controller.scope.value;
    final hint = switch (currentScope) {
      .up => '输入 UP 主 UID 或空间链接',
      .fav => '选择收藏夹，或输入 media_id / 收藏夹链接',
      .season => '输入合集 ID 或空间合集/系列链接',
      .bvids => '输入一个或多个 BV 号（空格/逗号分隔）',
      _ => '',
    };

    return Column(
      crossAxisAlignment: .start,
      children: [
        if (currentScope == .fav && controller.favFolders.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: .horizontal,
            child: Row(
              children: controller.favFolders
                  .map(
                    (f) => Padding(
                      padding: const .only(right: 6, bottom: 6),
                      child: ActionChip(
                        visualDensity: .compact,
                        label: Text(
                          '${f.title} (${f.mediaCount})',
                          style: const TextStyle(fontSize: 11),
                        ),
                        onPressed: () {
                          controller.scopeTargetController.text = f.id
                              .toString();
                        },
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
        TextField(
          controller: controller.scopeTargetController,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            border: const OutlineInputBorder(
              borderRadius: .all(.circular(8)),
            ),
            contentPadding: const .symmetric(horizontal: 10, vertical: 8),
          ),
        ),
      ],
    );
  }

  Widget _buildAdvancedPanel(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const .all(.circular(10)),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: 0.14),
        ),
      ),
      child: Padding(
        padding: const .all(10),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            TextField(
              controller: controller.matchPatternController,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                labelText: '正文匹配表达式（可选，留空同搜索词）',
                hintText: '例如：本地部署|量化（用于将召回词与内容匹配解耦）',
                border: OutlineInputBorder(
                  borderRadius: .all(.circular(8)),
                ),
                contentPadding: .symmetric(horizontal: 10, vertical: 8),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '并发数: ${controller.concurrency.value}',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(width: 8),
                for (final n in const [1, 2, 3, 4, 5])
                  Padding(
                    padding: const .only(right: 4),
                    child: ChoiceChip(
                      label: Text('$n', style: const TextStyle(fontSize: 11)),
                      visualDensity: .compact,
                      selected: controller.concurrency.value == n,
                      onSelected: (_) => controller.setConcurrency(n),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: .center,
              children: [
                Text('候选上限:', style: theme.textTheme.bodySmall),
                for (final limit in const [10, 20, 30])
                  ChoiceChip(
                    label: Text('$limit', style: const TextStyle(fontSize: 11)),
                    visualDensity: .compact,
                    selected: controller.candidateLimit.value == limit,
                    onSelected: (_) => controller.candidateLimit.value = limit,
                  ),
                const SizedBox(width: 4),
                FilterChip(
                  label: const Text('多P全搜', style: TextStyle(fontSize: 11)),
                  visualDensity: .compact,
                  selected: controller.includeAllParts.value,
                  onSelected: (v) => controller.includeAllParts.value = v,
                ),
                FilterChip(
                  label: const Text('有字幕跳过总结', style: TextStyle(fontSize: 11)),
                  visualDensity: .compact,
                  selected: controller.summaryFallbackOnly.value,
                  onSelected: (v) => controller.summaryFallbackOnly.value = v,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: .center,
              children: [
                Text('排序:', style: theme.textTheme.bodySmall),
                for (final o in const [
                  ArchiveFilterType.totalrank,
                  ArchiveFilterType.pubdate,
                  ArchiveFilterType.click,
                  ArchiveFilterType.stow,
                ])
                  ChoiceChip(
                    label: Text(o.desc, style: const TextStyle(fontSize: 11)),
                    visualDensity: .compact,
                    selected: controller.order.value == o,
                    onSelected: (_) => controller.order.value = o,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: .center,
              children: [
                Text('时长:', style: theme.textTheme.bodySmall),
                for (final d in VideoDurationType.values)
                  ChoiceChip(
                    label: Text(d.label, style: const TextStyle(fontSize: 11)),
                    visualDensity: .compact,
                    selected: controller.duration.value == d,
                    onSelected: (_) => controller.duration.value = d,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '当前抓取账号: ${controller.currentAccountLabel}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
