import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_engine.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:material_ui/material_ui.dart';

class VideoContentReaderSheet extends StatefulWidget {
  const VideoContentReaderSheet({
    super.key,
    required this.controller,
    required this.bvid,
    this.title,
    this.part = 1,
  });

  final ContentSearchController controller;
  final String bvid;
  final String? title;
  final int part;

  @override
  State<VideoContentReaderSheet> createState() =>
      _VideoContentReaderSheetState();
}

class _VideoContentReaderSheetState extends State<VideoContentReaderSheet> {
  final _filterCtrl = TextEditingController();
  late Future<SingleVideoReadResult> _future;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _future = widget.controller.readVideo(widget.bvid, part: widget.part);
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Material(
          color: colorScheme.surface,
          borderRadius: const .vertical(top: .circular(18)),
          child: Column(
            children: [
              Padding(
                padding: const .fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: .start,
                        children: [
                          Text(
                            widget.title ?? widget.bvid,
                            maxLines: 1,
                            overflow: .ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: theme.bold,
                            ),
                          ),
                          Text(
                            '${widget.bvid} · 缓存优先深读',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder<SingleVideoReadResult>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == .waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final data = snapshot.data;
                    if (data == null || data.meta == null) {
                      return Center(
                        child: Text(
                          data?.error ?? '未能读取视频内容',
                          style: TextStyle(color: colorScheme.error),
                        ),
                      );
                    }
                    final meta = data.meta!;
                    final content = data.content;
                    final cues = content?.subtitleCues ?? const <SubtitleCue>[];
                    final lowerFilter = _filter.trim().toLowerCase();
                    final visibleCues = lowerFilter.isEmpty
                        ? cues
                        : cues
                              .where(
                                (c) => c.content.toLowerCase().contains(
                                  lowerFilter,
                                ),
                              )
                              .toList();

                    return ListView(
                      controller: scrollController,
                      padding: const .fromLTRB(16, 4, 16, 24),
                      children: [
                        if (content?.summary?.isNotEmpty ?? false) ...[
                          Text(
                            'AI 总结',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: theme.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            content!.summary!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        if (content?.outlines?.isNotEmpty ?? false) ...[
                          Text(
                            '章节大纲',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: theme.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final sec in content!.outlines!) ...[
                            if (sec.title.isNotEmpty)
                              Padding(
                                padding: const .only(top: 6, bottom: 3),
                                child: Text(
                                  sec.title,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: theme.bold,
                                  ),
                                ),
                              ),
                            for (final p in sec.parts)
                              InkWell(
                                borderRadius: const .all(.circular(6)),
                                onTap: () => widget.controller.jumpToVideo(
                                  bvid: meta.bvid,
                                  aid: meta.aid,
                                  cid: content.cid,
                                  title: meta.title,
                                  cover: meta.cover,
                                  progressMs: p.timestamp * 1000,
                                  dimension: meta.toDimension(content.cid),
                                ),
                                child: Padding(
                                  padding: const .symmetric(
                                    vertical: 3,
                                    horizontal: 4,
                                  ),
                                  child: Row(
                                    crossAxisAlignment: .start,
                                    children: [
                                      Text(
                                        CitationParser.formatTimestamp(
                                          p.timestamp,
                                        ),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: theme.bold,
                                          color: colorScheme.primary,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          p.content,
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                          const SizedBox(height: 14),
                        ],
                        if (cues.isNotEmpty) ...[
                          Row(
                            children: [
                              Text(
                                '字幕原文 (${visibleCues.length}/${cues.length})',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: theme.bold,
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (content?.subtitleVia != null)
                                Text(
                                  content!.subtitleVia!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.outline,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _filterCtrl,
                            onChanged: (v) => setState(() => _filter = v),
                            style: const TextStyle(fontSize: 13),
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: '在字幕内快速筛选…',
                              prefixIcon: Icon(Icons.search, size: 18),
                              border: OutlineInputBorder(
                                borderRadius: .all(.circular(8)),
                              ),
                              contentPadding: .symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final cue in visibleCues)
                            InkWell(
                              borderRadius: const .all(.circular(6)),
                              onTap: () => widget.controller.jumpToVideo(
                                bvid: meta.bvid,
                                aid: meta.aid,
                                cid: content?.cid,
                                title: meta.title,
                                cover: meta.cover,
                                progressMs: (cue.from * 1000).round(),
                                dimension: meta.toDimension(content?.cid),
                              ),
                              child: Padding(
                                padding: const .symmetric(
                                  vertical: 4,
                                  horizontal: 4,
                                ),
                                child: Row(
                                  crossAxisAlignment: .start,
                                  children: [
                                    SizedBox(
                                      width: 52,
                                      child: Text(
                                        CitationParser.formatTimestamp(
                                          cue.from.round(),
                                        ),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colorScheme.primary,
                                          fontWeight: theme.bold,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        cue.content,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(height: 1.35),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ] else ...[
                          Text(
                            '当前视频暂无可读取的字幕或 AI 总结。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.outline,
                            ),
                          ),
                        ],
                        if (data.notes.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          for (final n in data.notes)
                            Text(
                              n,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.error,
                              ),
                            ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
