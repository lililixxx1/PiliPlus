import 'package:PiliPlus/pages/content_search/widgets/markdown_citation_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MarkdownParser.parseBlocks', () {
    test('parses headings, code blocks, quotes, lists, tables, dividers, and paragraphs', () {
      const md = '''
# 一级标题
## 二级标题

这是一段正文
第二行依然属于同一段

> 引用第一行
> 引用第二行

- 列表项 A
* 列表项 B

1. 有序一
2. 有序二

---

| 主题 | 时间 |
| --- | --- |
| 核心结论 | [BV1ab411c7mD 02:15] |

```dart
final x = 1;
```
''';
      final blocks = MarkdownParser.parseBlocks(md);
      expect(blocks[0], isA<MdHeadingBlock>());
      expect((blocks[0] as MdHeadingBlock).level, 1);
      expect((blocks[1] as MdHeadingBlock).level, 2);

      expect(blocks[2], isA<MdParagraphBlock>());
      expect((blocks[2] as MdParagraphBlock).text, '这是一段正文\n第二行依然属于同一段');

      expect(blocks[3], isA<MdBlockquoteBlock>());
      expect((blocks[3] as MdBlockquoteBlock).text, '引用第一行\n引用第二行');

      expect(blocks[4], isA<MdListBlock>());
      final ulItems = (blocks[4] as MdListBlock).items;
      expect(ulItems.length, 2);
      expect(ulItems.first.ordered, isFalse);

      expect(blocks[5], isA<MdListBlock>());
      final olItems = (blocks[5] as MdListBlock).items;
      expect(olItems.length, 2);
      expect(olItems.first.ordered, isTrue);
      expect(olItems.first.marker, '1.');

      expect(blocks[6], isA<MdDividerBlock>());

      expect(blocks[7], isA<MdTableBlock>());
      final table = blocks[7] as MdTableBlock;
      expect(table.headers, ['主题', '时间']);
      expect(table.rows.first, ['核心结论', '[BV1ab411c7mD 02:15]']);

      expect(blocks[8], isA<MdCodeBlock>());
      final code = blocks[8] as MdCodeBlock;
      expect(code.language, 'dart');
      expect(code.code, 'final x = 1;');
    });
  });

  group('MarkdownParser.parseInlines', () {
    test('parses bold, italic, code, links, and nested citations', () {
      final inlines = MarkdownParser.parseInlines(
        '见 **[BV1ab411c7mD 02:15]**、*斜体*、`code`、[文档](https://example.com) 和 [BV1xx411c7mD 01:05]',
      );

      final bold = inlines.whereType<MdBoldInline>().single;
      expect(bold.children.single, isA<MdCitationInline>());
      expect(
        (bold.children.single as MdCitationInline).citation.bvid,
        'BV1ab411c7mD',
      );
      expect(
        (bold.children.single as MdCitationInline).citation.seconds,
        135,
      );

      expect(inlines.whereType<MdItalicInline>().length, 1);
      expect(inlines.whereType<MdCodeInline>().single.code, 'code');

      final link = inlines.whereType<MdLinkInline>().single;
      expect(link.label, '文档');
      expect(link.url, 'https://example.com');

      final plainCitation = inlines.whereType<MdCitationInline>().single;
      expect(plainCitation.citation.bvid, 'BV1xx411c7mD');
      expect(plainCitation.citation.seconds, 65);
    });
  });
}
