import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:PiliPlus/pages/content_search/services/content_matcher.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:material_ui/material_ui.dart';

class ContentSearchResultCard extends StatefulWidget {
  const ContentSearchResultCard({
    super.key,
    required this.result,
    required this.pattern,
    required this.isRegex,
    required this.onJump,
    required this.onOpenReader,
  });

  final VideoSearchResult result;
  final String pattern;
  final bool isRegex;
  final void Function(ContentHit? hit) onJump;
  final VoidCallback onOpenReader;

  @override
  State<ContentSearchResultCard> createState() =>
      _ContentSearchResultCardState();
}

class _ContentSearchResultCardState extends State<ContentSearchResultCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final result = widget.result;
    final visibleHits = _expanded
        ? result.hits
        : result.hits.take(3).toList();
    final remaining = result.hits.length - visibleHits.length;

    return Card(
      margin: const .symmetric(horizontal: 12, vertical: 5),
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: const .all(.circular(12)),
        side: BorderSide(
          color: theme.dividerColor.withValues(alpha: 0.12),
        ),
      ),
      child: Padding(
        padding: const .all(10),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            InkWell(
              borderRadius: const .all(.circular(8)),
              onTap: () => widget.onJump(result.hits.firstOrNull),
              child: Row(
                crossAxisAlignment: .start,
                children: [
                  NetworkImgLayer(
                    src: result.cover,
                    width: 112,
                    height: 68,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      children: [
                        Text(
                          result.title,
                          maxLines: 2,
                          overflow: .ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: theme.bold,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          crossAxisAlignment: .center,
                          children: [
                            if (result.upName.isNotEmpty)
                              Text(
                                result.upName,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.outline,
                                ),
                              ),
                            if (result.play > 0)
                              Text(
                                '${NumUtils.numFormat(result.play)}播放',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.outline,
                                ),
                              ),
                            if (result.duration > 0)
                              Text(
                                DurationUtils.formatDuration(result.duration),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.outline,
                                ),
                              ),
                            if (result.fromCache)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colorScheme.tertiaryContainer,
                                  borderRadius: const .all(.circular(4)),
                                ),
                                child: Padding(
                                  padding: const .symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  child: Text(
                                    '缓存',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: colorScheme.onTertiaryContainer,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            for (final hit in visibleHits) _buildHitRow(context, hit),
            if (result.notes.isNotEmpty) ...[
              const SizedBox(height: 4),
              for (final note in result.notes)
                Text(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                    fontSize: 11,
                  ),
                ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${result.bvid} · 共 ${result.hits.length} 条命中',
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.outline,
                      fontSize: 11,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                if (remaining > 0 || (_expanded && result.hits.length > 3))
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const .symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      visualDensity: .compact,
                      tapTargetSize: .shrinkWrap,
                    ),
                    onPressed: () => setState(() => _expanded = !_expanded),
                    child: Text(
                      _expanded ? '收起' : '展开其余 $remaining 条',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const .symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    visualDensity: .compact,
                    tapTargetSize: .shrinkWrap,
                  ),
                  icon: const Icon(Icons.menu_book_outlined, size: 15),
                  label: const Text('深读', style: TextStyle(fontSize: 12)),
                  onPressed: widget.onOpenReader,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHitRow(BuildContext context, ContentHit hit) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasTs = hit.fromSec != null;
    final tsText = hasTs
        ? CitationParser.formatTimestamp(hit.fromSec!.round())
        : null;
    final sourceLabel = switch (hit.via) {
      'dm_grpc' => '${hit.source.label}·gRPC',
      'conclusion' => '${hit.source.label}·总结兜底',
      _ => hit.source.label,
    };

    final segments = ContentMatcher.buildHighlights(
      hit.content,
      pattern: widget.pattern,
      isRegex: widget.isRegex,
    );

    return Padding(
      padding: const .only(bottom: 5),
      child: InkWell(
        borderRadius: const .all(.circular(6)),
        onTap: () => widget.onJump(hit),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: const .all(.circular(6)),
          ),
          child: Padding(
            padding: const .symmetric(horizontal: 8, vertical: 6),
            child: Row(
              crossAxisAlignment: .start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: hasTs
                        ? colorScheme.primaryContainer
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: const .all(.circular(4)),
                  ),
                  child: Padding(
                    padding: const .symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      tsText != null ? '$sourceLabel $tsText' : sourceLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: theme.bold,
                        color: hasTs
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: theme.textTheme.bodySmall?.copyWith(
                        height: 1.35,
                        color: colorScheme.onSurface,
                      ),
                      children: segments
                          .map(
                            (seg) => TextSpan(
                              text: seg.text,
                              style: seg.isMatch
                                  ? TextStyle(
                                      backgroundColor: colorScheme
                                          .primaryContainer
                                          .withValues(alpha: 0.7),
                                      color: colorScheme.primary,
                                      fontWeight: theme.bold,
                                    )
                                  : null,
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
