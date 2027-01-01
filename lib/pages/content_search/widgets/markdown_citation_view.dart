import 'package:PiliPlus/common/widgets/gesture/tap_gesture_recognizer.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:material_ui/material_ui.dart';

sealed class MdBlock {
  const MdBlock();
}

final class MdHeadingBlock extends MdBlock {
  const MdHeadingBlock({required this.level, required this.text});
  final int level;
  final String text;
}

final class MdCodeBlock extends MdBlock {
  const MdCodeBlock({required this.language, required this.code});
  final String language;
  final String code;
}

final class MdBlockquoteBlock extends MdBlock {
  const MdBlockquoteBlock(this.text);
  final String text;
}

final class MdListItem {
  const MdListItem({
    required this.marker,
    required this.text,
    this.ordered = false,
  });

  final String marker;
  final String text;
  final bool ordered;
}

final class MdListBlock extends MdBlock {
  const MdListBlock(this.items);
  final List<MdListItem> items;
}

final class MdTableBlock extends MdBlock {
  const MdTableBlock({required this.headers, required this.rows});
  final List<String> headers;
  final List<List<String>> rows;
}

final class MdDividerBlock extends MdBlock {
  const MdDividerBlock();
}

final class MdParagraphBlock extends MdBlock {
  const MdParagraphBlock(this.text);
  final String text;
}

sealed class MdInline {
  const MdInline();
}

final class MdTextInline extends MdInline {
  const MdTextInline(this.text);
  final String text;
}

final class MdBoldInline extends MdInline {
  const MdBoldInline(this.children);
  final List<MdInline> children;
}

final class MdItalicInline extends MdInline {
  const MdItalicInline(this.children);
  final List<MdInline> children;
}

final class MdCodeInline extends MdInline {
  const MdCodeInline(this.code);
  final String code;
}

final class MdLinkInline extends MdInline {
  const MdLinkInline({required this.label, required this.url});
  final String label;
  final String url;
}

final class MdCitationInline extends MdInline {
  const MdCitationInline(this.citation);
  final CitationLinkSegment citation;
}

abstract final class MarkdownParser {
  static final _headingRe = RegExp(r'^(#{1,6})\s+(.+?)\s*#*$');
  static final _dividerRe = RegExp(r'^\s*(?:[-*_]\s*){3,}$');
  static final _blockquoteRe = RegExp(r'^\s*>\s?(.*)$');
  static final _ulRe = RegExp(r'^\s*[-*•]\s+(.*)$');
  static final _olRe = RegExp(r'^\s*(\d+)[.)]\s+(.*)$');
  static final _tableSepRe = RegExp(
    r'^\s*\|?\s*:?-{2,}:?\s*(?:\|\s*:?-{2,}:?\s*)+\|?\s*$',
  );
  static final _inlineTokenRe = RegExp(
    r'`([^`\n]+)`'
    r'|\[([^\]]+)\]\((https?://[^\s)]+)\)'
    r'|\*\*([^\n]+?)\*\*'
    r'|__([^\n]+?)__'
    r'|(?<!\*)\*([^*\n]+)\*(?!\*)'
    r'|(https?://[^\s)\]>]+)',
  );

  static List<String> _splitTableRow(String line) {
    var trimmed = line.trim();
    if (trimmed.startsWith('|')) {
      trimmed = trimmed.substring(1);
    }
    if (trimmed.endsWith('|')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed.split('|').map((c) => c.trim()).toList();
  }

  static bool _isSpecialBlockStart(List<String> lines, int idx) {
    final line = lines[idx];
    final trimmed = line.trim();
    if (trimmed.isEmpty) return true;
    if (trimmed.startsWith('```')) return true;
    if (_headingRe.hasMatch(trimmed)) return true;
    if (_dividerRe.hasMatch(trimmed)) return true;
    if (_blockquoteRe.hasMatch(line)) return true;
    if (_ulRe.hasMatch(line)) return true;
    if (_olRe.hasMatch(line)) return true;
    if (line.contains('|') &&
        idx + 1 < lines.length &&
        _tableSepRe.hasMatch(lines[idx + 1])) {
      return true;
    }
    return false;
  }

  static List<MdBlock> parseBlocks(String input) {
    if (input.trim().isEmpty) return const [];
    final lines = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final blocks = <MdBlock>[];
    var i = 0;

    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        i++;
        continue;
      }

      // Fenced code block.
      if (trimmed.startsWith('```')) {
        final lang = trimmed.substring(3).trim();
        i++;
        final codeLines = <String>[];
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          codeLines.add(lines[i]);
          i++;
        }
        if (i < lines.length && lines[i].trim().startsWith('```')) {
          i++;
        }
        blocks.add(MdCodeBlock(language: lang, code: codeLines.join('\n')));
        continue;
      }

      // Heading.
      final hMatch = _headingRe.firstMatch(trimmed);
      if (hMatch != null) {
        final level = hMatch.group(1)!.length.clamp(1, 4);
        blocks.add(MdHeadingBlock(level: level, text: hMatch.group(2)!.trim()));
        i++;
        continue;
      }

      // Horizontal rule.
      if (_dividerRe.hasMatch(trimmed)) {
        blocks.add(const MdDividerBlock());
        i++;
        continue;
      }

      // Pipe table.
      if (line.contains('|') &&
          i + 1 < lines.length &&
          _tableSepRe.hasMatch(lines[i + 1])) {
        final headers = _splitTableRow(line);
        i += 2;
        final rows = <List<String>>[];
        while (i < lines.length &&
            lines[i].trim().isNotEmpty &&
            lines[i].contains('|')) {
          final row = _splitTableRow(lines[i]);
          while (row.length < headers.length) {
            row.add('');
          }
          rows.add(row.length > headers.length
              ? row.sublist(0, headers.length)
              : row);
          i++;
        }
        blocks.add(MdTableBlock(headers: headers, rows: rows));
        continue;
      }

      // Blockquote.
      if (_blockquoteRe.hasMatch(line)) {
        final quoteLines = <String>[];
        while (i < lines.length) {
          final qMatch = _blockquoteRe.firstMatch(lines[i]);
          if (qMatch == null) break;
          quoteLines.add(qMatch.group(1)!.trimRight());
          i++;
        }
        blocks.add(MdBlockquoteBlock(quoteLines.join('\n')));
        continue;
      }

      // Unordered or ordered list.
      if (_ulRe.hasMatch(line) || _olRe.hasMatch(line)) {
        final items = <MdListItem>[];
        while (i < lines.length) {
          final cur = lines[i];
          final ulMatch = _ulRe.firstMatch(cur);
          if (ulMatch != null) {
            items.add(MdListItem(marker: '•', text: ulMatch.group(1)!.trim()));
            i++;
            continue;
          }
          final olMatch = _olRe.firstMatch(cur);
          if (olMatch != null) {
            items.add(
              MdListItem(
                marker: '${olMatch.group(1)!}.',
                text: olMatch.group(2)!.trim(),
                ordered: true,
              ),
            );
            i++;
            continue;
          }
          break;
        }
        blocks.add(MdListBlock(items));
        continue;
      }

      // Paragraph (merge consecutive plain lines).
      final paraLines = <String>[line.trimRight()];
      i++;
      while (i < lines.length && !_isSpecialBlockStart(lines, i)) {
        paraLines.add(lines[i].trimRight());
        i++;
      }
      blocks.add(MdParagraphBlock(paraLines.join('\n')));
    }

    return blocks;
  }

  static void _appendWithCitations(
    List<MdInline> out,
    String text,
    Map<String, int> videoDurationsSec,
    Map<String, Map<int, int>> videoPartDurationsSec,
  ) {
    if (text.isEmpty) return;
    final segments = CitationParser.parse(
      text,
      videoDurationsSec: videoDurationsSec,
      videoPartDurationsSec: videoPartDurationsSec,
    );
    for (final seg in segments) {
      switch (seg) {
        case CitationTextSegment(:final text):
          if (text.isNotEmpty) {
            out.add(MdTextInline(text));
          }
        case CitationLinkSegment():
          out.add(MdCitationInline(seg));
      }
    }
  }

  static List<MdInline> parseInlines(
    String text, {
    Map<String, int> videoDurationsSec = const {},
    Map<String, Map<int, int>> videoPartDurationsSec = const {},
  }) {
    if (text.isEmpty) return const [];
    final out = <MdInline>[];
    var cursor = 0;

    for (final match in _inlineTokenRe.allMatches(text)) {
      if (match.start > cursor) {
        _appendWithCitations(
          out,
          text.substring(cursor, match.start),
          videoDurationsSec,
          videoPartDurationsSec,
        );
      }

      final codeText = match.group(1);
      final linkLabel = match.group(2);
      final linkUrl = match.group(3);
      final boldStar = match.group(4);
      final boldUnder = match.group(5);
      final italicStar = match.group(6);
      final bareUrl = match.group(7);

      if (codeText != null) {
        out.add(MdCodeInline(codeText));
      } else if (linkLabel != null && linkUrl != null) {
        out.add(MdLinkInline(label: linkLabel, url: linkUrl));
      } else if (boldStar != null || boldUnder != null) {
        final inner = boldStar ?? boldUnder!;
        out.add(
          MdBoldInline(
            parseInlines(
              inner,
              videoDurationsSec: videoDurationsSec,
              videoPartDurationsSec: videoPartDurationsSec,
            ),
          ),
        );
      } else if (italicStar != null) {
        out.add(
          MdItalicInline(
            parseInlines(
              italicStar,
              videoDurationsSec: videoDurationsSec,
              videoPartDurationsSec: videoPartDurationsSec,
            ),
          ),
        );
      } else if (bareUrl != null) {
        out.add(MdLinkInline(label: bareUrl, url: bareUrl));
      }

      cursor = match.end;
    }

    if (cursor < text.length) {
      _appendWithCitations(
        out,
        text.substring(cursor),
        videoDurationsSec,
        videoPartDurationsSec,
      );
    }
    return out;
  }
}

class MarkdownCitationView extends StatelessWidget {
  const MarkdownCitationView({
    super.key,
    required this.markdown,
    this.videoDurationsSec = const {},
    this.videoPartDurationsSec = const {},
    this.onTapCitation,
    this.onTapUrl,
  });

  final String markdown;
  final Map<String, int> videoDurationsSec;
  final Map<String, Map<int, int>> videoPartDurationsSec;
  final void Function(CitationLinkSegment citation)? onTapCitation;
  final void Function(String url)? onTapUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final blocks = MarkdownParser.parseBlocks(markdown);
    if (blocks.isEmpty) return const SizedBox.shrink();

    final baseStyle = (theme.textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
          fontSize: 13.5,
          height: 1.55,
          color: colorScheme.onSurface,
        );

    return SelectionArea(
      child: Column(
        crossAxisAlignment: .start,
        children: [
          for (var i = 0; i < blocks.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _buildBlock(blocks[i], theme, colorScheme, baseStyle),
          ],
        ],
      ),
    );
  }

  Widget _buildBlock(
    MdBlock block,
    ThemeData theme,
    ColorScheme colorScheme,
    TextStyle baseStyle,
  ) {
    return switch (block) {
      MdHeadingBlock(:final level, :final text) => Padding(
        padding: .only(top: level <= 2 ? 4 : 2, bottom: 2),
        child: Text.rich(
          _buildInlinesSpan(
            MarkdownParser.parseInlines(
              text,
              videoDurationsSec: videoDurationsSec,
              videoPartDurationsSec: videoPartDurationsSec,
            ),
            theme,
            colorScheme,
            baseStyle.copyWith(
              fontWeight: theme.bold,
              fontSize: switch (level) {
                1 => 16.5,
                2 => 15.5,
                3 => 14.5,
                _ => 13.5,
              },
              height: 1.4,
            ),
          ),
        ),
      ),
      MdCodeBlock(:final language, :final code) => Container(
        width: .infinity,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: const .all(.circular(8)),
        ),
        padding: const .symmetric(horizontal: 10, vertical: 8),
        child: SingleChildScrollView(
          scrollDirection: .horizontal,
          child: Column(
            crossAxisAlignment: .start,
            children: [
              if (language.isNotEmpty)
                Padding(
                  padding: const .only(bottom: 4),
                  child: Text(
                    language,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: colorScheme.outline,
                      fontWeight: theme.bold,
                    ),
                  ),
                ),
              Text(
                code,
                style: baseStyle.copyWith(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
      MdBlockquoteBlock(:final text) => ClipRRect(
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(6),
          bottomRight: Radius.circular(6),
        ),
        child: Container(
          width: .infinity,
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
            border: Border(
              left: BorderSide(
                color: colorScheme.primary.withValues(alpha: 0.75),
                width: 3,
              ),
            ),
          ),
          padding: const .symmetric(horizontal: 10, vertical: 6),
          child: Text.rich(
            _buildInlinesSpan(
              MarkdownParser.parseInlines(
                text,
                videoDurationsSec: videoDurationsSec,
              ),
              theme,
              colorScheme,
              baseStyle.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ),
        ),
      ),
      MdListBlock(:final items) => Column(
        crossAxisAlignment: .start,
        children: [
          for (final item in items)
            Padding(
              padding: const .only(bottom: 3),
              child: Row(
                crossAxisAlignment: .start,
                children: [
                  SizedBox(
                    width: item.ordered ? 22 : 16,
                    child: Text(
                      item.marker,
                      style: baseStyle.copyWith(
                        fontWeight: theme.bold,
                        color: colorScheme.primary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      _buildInlinesSpan(
                        MarkdownParser.parseInlines(
                          item.text,
                          videoDurationsSec: videoDurationsSec,
                          videoPartDurationsSec: videoPartDurationsSec,
                        ),
                        theme,
                        colorScheme,
                        baseStyle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      MdTableBlock(:final headers, :final rows) => SingleChildScrollView(
        scrollDirection: .horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.65),
            borderRadius: const .all(.circular(6)),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.7,
                ),
              ),
              children: [
                for (final cell in headers)
                  Padding(
                    padding: const .symmetric(horizontal: 8, vertical: 6),
                    child: Text.rich(
                      _buildInlinesSpan(
                        MarkdownParser.parseInlines(
                          cell,
                          videoDurationsSec: videoDurationsSec,
                          videoPartDurationsSec: videoPartDurationsSec,
                        ),
                        theme,
                        colorScheme,
                        baseStyle.copyWith(
                          fontWeight: theme.bold,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            for (final row in rows)
              TableRow(
                children: [
                  for (final cell in row)
                    Padding(
                      padding: const .symmetric(horizontal: 8, vertical: 5),
                      child: Text.rich(
                        _buildInlinesSpan(
                          MarkdownParser.parseInlines(
                            cell,
                            videoDurationsSec: videoDurationsSec,
                          ),
                          theme,
                          colorScheme,
                          baseStyle.copyWith(fontSize: 12.5),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
      MdDividerBlock() => Divider(
        height: 12,
        color: colorScheme.outlineVariant.withValues(alpha: 0.5),
      ),
      MdParagraphBlock(:final text) => Text.rich(
        _buildInlinesSpan(
          MarkdownParser.parseInlines(
            text,
            videoDurationsSec: videoDurationsSec,
          ),
          theme,
          colorScheme,
          baseStyle,
        ),
      ),
    };
  }

  TextSpan _buildInlinesSpan(
    List<MdInline> inlines,
    ThemeData theme,
    ColorScheme colorScheme,
    TextStyle style,
  ) {
    return TextSpan(
      style: style,
      children: [
        for (final node in inlines)
          switch (node) {
            MdTextInline(:final text) => TextSpan(text: text),
            MdBoldInline(:final children) => _buildInlinesSpan(
              children,
              theme,
              colorScheme,
              style.copyWith(fontWeight: theme.bold),
            ),
            MdItalicInline(:final children) => _buildInlinesSpan(
              children,
              theme,
              colorScheme,
              style.copyWith(fontStyle: .italic),
            ),
            MdCodeInline(:final code) => TextSpan(
              text: code,
              style: style.copyWith(
                fontFamily: 'monospace',
                fontSize: (style.fontSize ?? 13.5) - 1,
                backgroundColor: colorScheme.surfaceContainerHighest,
              ),
            ),
            MdLinkInline(:final label, :final url) => TextSpan(
              text: label,
              style: style.copyWith(
                color: colorScheme.primary,
                decoration: .underline,
                decorationColor: colorScheme.primary.withValues(alpha: 0.45),
              ),
              recognizer: onTapUrl != null
                  ? (NoDeadlineTapGestureRecognizer()
                      ..onTap = () => onTapUrl!(url))
                  : null,
            ),
            MdCitationInline(:final citation) => TextSpan(
              text: citation.raw,
              style: style.copyWith(
                color: colorScheme.primary,
                fontWeight: theme.bold,
                decoration: .underline,
                decorationColor: colorScheme.primary.withValues(alpha: 0.5),
              ),
              recognizer: onTapCitation != null
                  ? (NoDeadlineTapGestureRecognizer()
                      ..onTap = () => onTapCitation!(citation))
                  : null,
            ),
          },
      ],
    );
  }
}
