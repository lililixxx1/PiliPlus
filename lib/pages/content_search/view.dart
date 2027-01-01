import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/widgets/ai_qa_sheet.dart';
import 'package:PiliPlus/pages/content_search/widgets/filter_bar.dart';
import 'package:PiliPlus/pages/content_search/widgets/llm_config_sheet.dart';
import 'package:PiliPlus/pages/content_search/widgets/result_card.dart';
import 'package:PiliPlus/pages/content_search/widgets/video_reader_sheet.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ContentSearchPage extends StatefulWidget {
  const ContentSearchPage({super.key});

  @override
  State<ContentSearchPage> createState() => _ContentSearchPageState();
}

class _ContentSearchPageState extends State<ContentSearchPage> {
  final _tag = Utils.generateRandomString(6);
  late final ContentSearchController _controller;

  @override
  void initState() {
    super.initState();
    _controller = Get.put(ContentSearchController(), tag: _tag);
  }

  @override
  void dispose() {
    Get.delete<ContentSearchController>(tag: _tag);
    super.dispose();
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ContentLlmConfigSheet(controller: _controller),
    );
  }

  void _openAiQaSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ContentAiQaSheet(
        controller: _controller,
        onOpenSettings: _openSettingsSheet,
      ),
    );
  }

  void _openReaderSheet(VideoSearchResult item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VideoContentReaderSheet(
        controller: _controller,
        bvid: item.bvid,
        title: item.title,
        part: item.hits.firstOrNull?.part ?? 1,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SimpleScaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller.queryController,
          textInputAction: .search,
          onSubmitted: (_) => _controller.startSearch(),
          decoration: const InputDecoration(
            hintText: '搜字幕 / AI总结 / 简介',
            border: InputBorder.none,
            visualDensity: .standard,
          ),
        ),
        actions: [
          Obx(
            () => _controller.isSearching.value
                ? IconButton(
                    tooltip: '停止搜索',
                    icon: const Icon(Icons.stop_circle_outlined, size: 22),
                    onPressed: _controller.stopSearch,
                  )
                : IconButton(
                    tooltip: '开始内容搜索',
                    icon: const Icon(Icons.search, size: 22),
                    onPressed: _controller.startSearch,
                  ),
          ),
          IconButton(
            tooltip: 'AI 综合问答',
            icon: const Icon(Icons.auto_awesome_outlined, size: 20),
            onPressed: _openAiQaSheet,
          ),
          IconButton(
            tooltip: '设置与缓存',
            icon: const Icon(Icons.tune_outlined, size: 20),
            onPressed: _openSettingsSheet,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ViewSafeArea.horizontal(
        child: Column(
          children: [
            ContentSearchFilterBar(controller: _controller),
            _buildProgressBanner(theme, colorScheme),
            Expanded(
              child: Obx(() => _buildBody(theme, colorScheme)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressBanner(ThemeData theme, ColorScheme colorScheme) {
    return Obx(() {
      if (!_controller.isSearching.value) {
        return const SizedBox.shrink();
      }
      final p = _controller.progress.value;
      final ratio = p != null && p.total > 0
          ? (p.processed / p.total).clamp(0.0, 1.0)
          : null;
      return ColoredBox(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        child: Column(
          mainAxisSize: .min,
          children: [
            LinearProgressIndicator(value: ratio, minHeight: 2.5),
            Padding(
              padding: const .symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      p == null
                          ? '正在准备检索…'
                          : '${p.stage} ${p.processed}/${p.total} · 命中 ${p.hitVideos} · 缓存 ${p.cacheHits} · 请求 ${p.networkRequests}',
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildBody(ThemeData theme, ColorScheme colorScheme) {
    final rep = _controller.report.value;
    if (rep == null) {
      if (_controller.isSearching.value) {
        return Center(
          child: Padding(
            padding: const .all(24),
            child: Column(
              mainAxisSize: .min,
              children: [
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(height: 12),
                Text(
                  '正在检索内容层…',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return Center(
        child: Padding(
          padding: const .all(24),
          child: Column(
            mainAxisSize: .min,
            children: [
              Icon(
                Icons.manage_search_rounded,
                size: 52,
                color: colorScheme.outline.withValues(alpha: 0.55),
              ),
              const SizedBox(height: 12),
              Text(
                'B 站内容层与 AI 搜索引擎',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: theme.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '直接检索字幕、官方 AI 总结、简介与标签；\n'
                '命中结果自动缓存 30 天，支持离线复查与时间戳空降播放。\n'
                '如需综合分析，可点击右上角星标进入 AI 问答。',
                textAlign: .center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.outline,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final headerItems = <Widget>[
      if (rep.stoppedReason != null)
        Container(
          margin: const .fromLTRB(12, 8, 12, 2),
          padding: const .all(10),
          decoration: BoxDecoration(
            color: colorScheme.errorContainer,
            borderRadius: const .all(.circular(10)),
          ),
          child: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rep.stoppedReason!.label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer,
                    fontWeight: theme.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      Padding(
        padding: const .fromLTRB(14, 8, 12, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${rep.cacheOnly ? "纯缓存" : "在线"}检索完成 · '
                '候选 ${rep.candidatesCount} · 命中 ${rep.results.length} 个视频 · '
                '缓存命中 ${rep.cacheHits} · 请求 ${rep.networkRequests} · '
                '${(rep.durationMs / 1000).toStringAsFixed(1)}s',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.outline,
                ),
              ),
            ),
            if (rep.results.isNotEmpty) ...[
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                style: const ButtonStyle(
                  visualDensity: .compact,
                  tapTargetSize: .shrinkWrap,
                ),
                onPressed: _openAiQaSheet,
                icon: const Icon(Icons.auto_awesome, size: 15),
                label: const Text('AI 综合问答', style: TextStyle(fontSize: 12)),
              ),
            ],
          ],
        ),
      ),
      if (rep.errors.isNotEmpty)
        Padding(
          padding: const .symmetric(horizontal: 14, vertical: 2),
          child: Text(
            '部分请求提示 (${rep.errors.length}): ${rep.errors.first.stage} - ${rep.errors.first.message}',
            maxLines: 2,
            overflow: .ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.error,
              fontSize: 11,
            ),
          ),
        ),
    ];

    if (rep.results.isEmpty) {
      return ListView(
        padding: const .only(bottom: 24),
        children: [
          ...headerItems,
          Padding(
            padding: const .fromLTRB(16, 20, 16, 12),
            child: Text(
              rep.candidatePool.isEmpty
                  ? '未找到匹配视频，请尝试缩短关键词或切换检索范围。'
                  : '内容层暂无匹配，以下是已召回的候选池（供判断搜索词是否对路）：',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: theme.bold,
              ),
            ),
          ),
          for (final cand in rep.candidatePool)
            ListTile(
              dense: true,
              title: Text(
                cand.title.isNotEmpty ? cand.title : cand.bvid,
                maxLines: 1,
                overflow: .ellipsis,
              ),
              subtitle: Text(
                '${cand.bvid}${cand.upName.isNotEmpty ? " · ${cand.upName}" : ""}${cand.play > 0 ? " · ${NumUtils.numFormat(cand.play)}播放" : ""}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.outline,
                ),
              ),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => _controller.jumpToVideo(
                bvid: cand.bvid,
                aid: cand.aid,
                cid: cand.cid,
                title: cand.title,
                cover: cand.cover,
              ),
            ),
        ],
      );
    }

    return ListView.builder(
      padding: const .only(bottom: 24),
      itemCount: headerItems.length + rep.results.length,
      itemBuilder: (context, index) {
        if (index < headerItems.length) {
          return headerItems[index];
        }
        final item = rep.results[index - headerItems.length];
        return ContentSearchResultCard(
          result: item,
          pattern: rep.matchPattern,
          isRegex: rep.isRegex,
          onJump: (hit) => _controller.jumpToVideo(
            bvid: item.bvid,
            aid: item.aid,
            cid: hit?.cid,
            progressMs: hit?.progressMs,
            title: item.title,
            cover: item.cover,
            dimension: item.meta?.toDimension(hit?.cid),
          ),
          onOpenReader: () => _openReaderSheet(item),
        );
      },
    );
  }
}
