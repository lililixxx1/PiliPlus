import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/services/citation_parser.dart';
import 'package:PiliPlus/pages/content_search/services/content_bili_api.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_cache.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_engine.dart';
import 'package:PiliPlus/pages/content_search/services/llm_service.dart';
import 'package:PiliPlus/pages/content_search/widgets/llm_config_sheet.dart';
import 'package:PiliPlus/pages/content_search/widgets/markdown_citation_view.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

class VideoCompanionSheet extends StatefulWidget {
  const VideoCompanionSheet({
    super.key,
    required this.bvid,
    this.aid,
    this.cid,
    this.title,
    this.part = 1,
    this.onSeek,
    this.controller,
    this.initialTab = 0,
  });

  final String bvid;
  final int? aid;
  final int? cid;
  final String? title;
  final int part;
  final ValueChanged<Duration>? onSeek;
  final ContentSearchController? controller;
  final int initialTab;

  static Future<void> show(
    BuildContext context, {
    required String bvid,
    int? aid,
    int? cid,
    String? title,
    int part = 1,
    ValueChanged<Duration>? onSeek,
    ContentSearchController? controller,
    int initialTab = 0,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VideoCompanionSheet(
        bvid: bvid,
        aid: aid,
        cid: cid,
        title: title,
        part: part,
        onSeek: onSeek,
        controller: controller,
        initialTab: initialTab,
      ),
    );
  }

  @override
  State<VideoCompanionSheet> createState() => _VideoCompanionSheetState();
}

class _VideoCompanionSheetState extends State<VideoCompanionSheet> {
  final _filterCtrl = TextEditingController();
  final _aiQuestionCtrl = TextEditingController();
  final _chatScrollCtrl = ScrollController();

  late final ContentSearchCache _cache;
  late final ContentSearchEngine _engine;
  late final LlmService _llmService;

  late LlmConfig _llmConfig;
  late ContentFetchAccountSelection _accountSelection;

  SingleVideoReadResult? _readResult;
  bool _isLoadingContent = true;
  String _filter = '';

  final List<AiChatTurn> _messages = [];
  bool _aiLoading = false;
  CancelToken? _aiCancelToken;
  int _contentLoadSeq = 0;
  int _aiSessionSeq = 0;
  int _aiRequestSeq = 0;

  static const _quickPrompts = <({String label, String prompt})>[
    (
      label: '提炼核心要点与时间轴',
      prompt: '请提炼这期视频的核心要点，并按时间轴附上可点击的 [BV号 mm:ss] 引用。',
    ),
    (
      label: '整理关键概念与步骤',
      prompt: '请梳理视频中提到的关键概念、工具或实操步骤，并附上 [BV号 mm:ss] 引用。',
    ),
    (
      label: '这期视频值不值得看？',
      prompt: '请客观评价这期视频的信息密度、适合人群和核心收获，并引用关键片段 [BV号 mm:ss]。',
    ),
  ];

  @override
  void initState() {
    super.initState();
    final ctrl = widget.controller;
    if (ctrl != null) {
      _cache = ctrl.cache;
      _engine = ctrl.engine;
      _llmService = ctrl.llmService;
      _llmConfig = ctrl.llmConfig.value;
      _accountSelection = ctrl.accountSelection.value;
    } else {
      _cache = ContentSearchCache();
      _engine = ContentSearchEngine(
        api: const PiliContentBiliApi(),
        cache: _cache,
        onRefreshWbiKeys: PiliContentBiliApi.invalidateWbiCache,
      );
      _llmService = LlmService();
      _llmConfig = LlmConfig.loadFromBox(
        GStorage.setting,
        secretBox: GStorage.contentSearchSecrets,
      );
      final savedAccount =
          GStorage.setting.get(SettingBoxKey.contentSearchAccountMid)
              as String?;
      _accountSelection = ContentFetchAccountSelection.fromStorageValue(
        savedAccount,
      );
    }
    _loadVideoContent();
  }

  @override
  void dispose() {
    _aiCancelToken?.cancel();
    _filterCtrl.dispose();
    _aiQuestionCtrl.dispose();
    _chatScrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadVideoContent() async {
    final loadSeq = ++_contentLoadSeq;
    setState(() => _isLoadingContent = true);
    try {
      final res = await _engine.readSingleVideo(
        widget.bvid,
        part: widget.part,
        accountSelection: _accountSelection,
      );
      if (!mounted || loadSeq != _contentLoadSeq) return;
      setState(() {
        _readResult = res;
        _isLoadingContent = false;
      });
    } catch (e) {
      if (!mounted || loadSeq != _contentLoadSeq) return;
      setState(() {
        _readResult = SingleVideoReadResult(
          meta: null,
          notes: const [],
          error: e.toString(),
        );
        _isLoadingContent = false;
      });
    }
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ContentLlmConfigSheet(
        controller: widget.controller,
        onConfigSaved: (cfg) {
          if (!mounted) return;
          final switched = !_llmConfig.hasSameServiceTarget(cfg);
          setState(() => _llmConfig = cfg);
          if (switched && (_messages.isNotEmpty || _aiLoading)) {
            _clearChat();
            SmartDialog.showToast('已切换 AI 服务并开启新对话');
          }
        },
        onAccountChanged: (acc) {
          if (!mounted) return;
          final changed = _accountSelection != acc;
          setState(() => _accountSelection = acc);
          if (changed) {
            _clearChat();
            _loadVideoContent();
          }
        },
      ),
    );
  }

  Future<void> _jumpToTimestamp({
    required String bvid,
    required int seconds,
    int? aid,
    int? cid,
    int? part,
    String? title,
    String? cover,
  }) async {
    final safeSeconds = seconds < 0 ? 0 : seconds;
    final sameVideo = bvid.toLowerCase() == widget.bvid.toLowerCase();
    final samePart = part == null || part == widget.part;
    if (sameVideo && samePart && widget.onSeek != null) {
      widget.onSeek!(Duration(seconds: safeSeconds));
      SmartDialog.showToast(
        '已跳转至 ${CitationParser.formatTimestamp(safeSeconds)}',
      );
      return;
    }

    final ctrl = widget.controller;
    if (ctrl != null) {
      await ctrl.jumpToVideo(
        bvid: bvid,
        aid: aid,
        cid: cid,
        part: part,
        title: title,
        cover: cover,
        progressMs: safeSeconds * 1000,
        dimension: _readResult?.meta?.bvid == bvid
            ? _readResult?.meta?.toDimension(cid)
            : null,
      );
      return;
    }

    var resolvedCid = cid;
    var resolvedAid = aid;
    var resolvedTitle = title;
    var resolvedCover = cover;
    final meta = _cache.getMeta(bvid);
    if (meta != null) {
      if (resolvedCid == null || resolvedCid <= 0) {
        if (part != null && part > 0) {
          resolvedCid = meta.pages
              .firstWhereOrNull((p) => p.page == part)
              ?.cid;
        } else {
          resolvedCid = meta.pages.firstOrNull?.cid;
        }
      }
      resolvedAid ??= meta.aid;
      resolvedTitle ??= meta.title;
      resolvedCover ??= meta.cover;
    }
    var resolvedDim = meta?.toDimension(resolvedCid);

    if (resolvedCid == null || resolvedCid <= 0) {
      SmartDialog.showLoading(msg: '正在解析视频信息…');
      try {
        final pageItem = await SearchHttp.ab2cWithDimension(bvid: bvid);
        resolvedCid = pageItem?.cid;
        resolvedDim ??= pageItem?.dimension;
      } finally {
        SmartDialog.dismiss();
      }
    }
    if (resolvedCid == null || resolvedCid <= 0) {
      SmartDialog.showToast('无法获取视频 cid');
      return;
    }
    await PageUtils.toVideoPage(
      bvid: bvid,
      aid: resolvedAid,
      cid: resolvedCid,
      title: resolvedTitle,
      cover: resolvedCover,
      progress: safeSeconds * 1000,
      dimension: resolvedDim,
    );
  }

  void _scrollChatToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_chatScrollCtrl.hasClients) return;
      _chatScrollCtrl.animateTo(
        _chatScrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _clearChat() {
    _aiSessionSeq++;
    _aiCancelToken?.cancel();
    _aiCancelToken = null;
    setState(() {
      _aiLoading = false;
      _messages.clear();
    });
  }

  Future<void> _askAi([String? presetQuestion]) async {
    final data = _readResult;
    if (data == null || data.meta == null) {
      SmartDialog.showToast('视频内容尚未加载完成');
      return;
    }
    final q = (presetQuestion ?? _aiQuestionCtrl.text).trim();
    if (q.isEmpty) {
      SmartDialog.showToast('请输入想问的问题');
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    final priorHistory = List<AiChatTurn>.from(_messages);
    _aiQuestionCtrl.clear();
    _aiCancelToken?.cancel();
    final cancelToken = CancelToken();
    _aiCancelToken = cancelToken;
    final sessionSeq = _aiSessionSeq;
    final reqSeq = ++_aiRequestSeq;

    setState(() {
      _messages.add(
        AiChatTurn(
          role: .user,
          content: q,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _aiLoading = true;
    });
    _scrollChatToBottom();

    try {
      final contextText = LlmService.buildSingleVideoPromptContext(
        meta: data.meta!,
        content: data.content,
        question: '',
      );
      final answer = await _llmService.ask(
        config: _llmConfig,
        question: q,
        history: priorHistory,
        contextOverride: contextText,
        cancelToken: cancelToken,
      );
      if (!mounted ||
          sessionSeq != _aiSessionSeq ||
          reqSeq != _aiRequestSeq ||
          cancelToken.isCancelled) {
        return;
      }
      setState(() {
        _messages.add(
          AiChatTurn(
            role: .assistant,
            content: answer,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      });
    } catch (e) {
      if (!mounted ||
          sessionSeq != _aiSessionSeq ||
          reqSeq != _aiRequestSeq ||
          cancelToken.isCancelled) {
        return;
      }
      setState(() {
        _messages.add(
          AiChatTurn(
            role: .assistant,
            content: '',
            error: e.toString(),
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      });
    } finally {
      if (mounted &&
          sessionSeq == _aiSessionSeq &&
          reqSeq == _aiRequestSeq) {
        if (_aiCancelToken == cancelToken) {
          _aiCancelToken = null;
        }
        setState(() => _aiLoading = false);
        _scrollChatToBottom();
      }
    }
  }

  String? _precedingUserPrompt(int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (_messages[i].isUser && _messages[i].content.trim().isNotEmpty) {
        return _messages[i].content;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;

    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab.clamp(0, 1),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.80,
        minChildSize: 0.48,
        maxChildSize: 0.95,
        builder: (context, sheetScrollController) {
          return Material(
            color: colorScheme.surface,
            borderRadius: const .vertical(top: .circular(18)),
            child: Padding(
              padding: EdgeInsets.only(bottom: viewInsetsBottom),
              child: Column(
                children: [
                  Padding(
                    padding: const .fromLTRB(16, 12, 8, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: .start,
                            children: [
                              Text(
                                widget.title ??
                                    _readResult?.meta?.title ??
                                    widget.bvid,
                                maxLines: 1,
                                overflow: .ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: theme.bold,
                                ),
                              ),
                              Text(
                                '${widget.bvid} · 缓存优先深读 / AI 伴读',
                                maxLines: 1,
                                overflow: .ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.outline,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '模型与账号设置',
                          icon: const Icon(Icons.settings_outlined, size: 20),
                          onPressed: _openSettings,
                        ),
                        IconButton(
                          tooltip: '关闭',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  TabBar(
                    dividerColor: colorScheme.outlineVariant.withValues(
                      alpha: 0.35,
                    ),
                    labelStyle: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: theme.bold,
                      fontSize: 13.5,
                    ),
                    tabs: const [
                      Tab(text: '深读', height: 38),
                      Tab(text: 'AI 伴读', height: 38),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _buildReaderTab(
                          theme,
                          colorScheme,
                          sheetScrollController,
                        ),
                        _buildAiTab(theme, colorScheme),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildReaderTab(
    ThemeData theme,
    ColorScheme colorScheme,
    ScrollController scrollController,
  ) {
    if (_isLoadingContent) {
      return const Center(child: CircularProgressIndicator());
    }
    final data = _readResult;
    if (data == null || data.meta == null) {
      return Center(
        child: Padding(
          padding: const .all(20),
          child: Column(
            mainAxisSize: .min,
            children: [
              Text(
                data?.error ?? '未能读取视频内容',
                textAlign: .center,
                style: TextStyle(color: colorScheme.error),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('重新加载'),
                onPressed: _loadVideoContent,
              ),
            ],
          ),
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
              .where((c) => c.content.toLowerCase().contains(lowerFilter))
              .toList();

    return ListView(
      controller: scrollController,
      padding: const .fromLTRB(16, 10, 16, 24),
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
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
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
                onTap: () => _jumpToTimestamp(
                  bvid: meta.bvid,
                  aid: meta.aid,
                  cid: content.cid,
                  title: meta.title,
                  cover: meta.cover,
                  seconds: p.timestamp,
                ),
                child: Padding(
                  padding: const .symmetric(vertical: 3, horizontal: 4),
                  child: Row(
                    crossAxisAlignment: .start,
                    children: [
                      Text(
                        CitationParser.formatTimestamp(p.timestamp),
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
              contentPadding: .symmetric(horizontal: 10, vertical: 8),
            ),
          ),
          const SizedBox(height: 8),
          for (final cue in visibleCues)
            InkWell(
              borderRadius: const .all(.circular(6)),
              onTap: () => _jumpToTimestamp(
                bvid: meta.bvid,
                aid: meta.aid,
                cid: content?.cid,
                title: meta.title,
                cover: meta.cover,
                seconds: cue.from.round(),
              ),
              child: Padding(
                padding: const .symmetric(vertical: 4, horizontal: 4),
                child: Row(
                  crossAxisAlignment: .start,
                  children: [
                    SizedBox(
                      width: 52,
                      child: Text(
                        CitationParser.formatTimestamp(cue.from.round()),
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
                        style: theme.textTheme.bodySmall?.copyWith(
                          height: 1.35,
                        ),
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
  }

  Widget _buildAiTab(ThemeData theme, ColorScheme colorScheme) {
    final meta = _readResult?.meta;
    final durationsMap = meta != null && meta.duration > 0
        ? {meta.bvid: meta.duration}
        : const <String, int>{};

    return Padding(
      padding: const .fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_llmConfig.provider.label} · ${_llmConfig.effectiveModel}',
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.outline,
                    fontSize: 11.5,
                  ),
                ),
              ),
              if (_messages.isNotEmpty)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: .compact,
                    padding: const .symmetric(horizontal: 6),
                  ),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                  label: const Text('清空', style: TextStyle(fontSize: 12)),
                  onPressed: _clearChat,
                ),
            ],
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: .horizontal,
            child: Row(
              children: [
                for (final item in _quickPrompts)
                  Padding(
                    padding: const .only(right: 6),
                    child: ActionChip(
                      visualDensity: .compact,
                      avatar: const Icon(Icons.auto_awesome, size: 14),
                      label: Text(
                        item.label,
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: _isLoadingContent
                          ? null
                          : () => _askAi(item.prompt),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _isLoadingContent
                ? const Center(
                    child: Column(
                      mainAxisSize: .min,
                      children: [
                        CircularProgressIndicator(strokeWidth: 2.5),
                        SizedBox(height: 10),
                        Text('正在准备字幕与总结…', style: TextStyle(fontSize: 12)),
                      ],
                    ),
                  )
                : meta == null
                ? Center(
                    child: Column(
                      mainAxisSize: .min,
                      children: [
                        Text(
                          _readResult?.error ?? '未能加载视频内容',
                          style: TextStyle(color: colorScheme.error),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('重新加载'),
                          onPressed: _loadVideoContent,
                        ),
                      ],
                    ),
                  )
                : _messages.isEmpty && !_aiLoading
                ? ListView(
                    padding: const .only(top: 12),
                    children: [
                      Text(
                        '基于当前视频的字幕、AI 总结、章节大纲与简介进行多轮问答。\n'
                        '点击回答中的 [${meta.bvid} mm:ss] 引用即可空降播放。\n'
                        '模型请求使用独立 Dio，绝不携带 B 站 Cookie。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.outline,
                          height: 1.55,
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    controller: _chatScrollCtrl,
                    padding: const .symmetric(vertical: 4),
                    itemCount: _messages.length + (_aiLoading ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= _messages.length) {
                        return Align(
                          alignment: .centerLeft,
                          child: Container(
                            margin: const .only(bottom: 10),
                            padding: const .symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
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
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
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

                      final turn = _messages[index];
                      if (turn.isUser) {
                        return Align(
                          alignment: .centerRight,
                          child: Container(
                            margin: const .only(bottom: 10, left: 48),
                            padding: const .symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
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

                      if (turn.isError) {
                        final retryPrompt = _precedingUserPrompt(index);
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
                                    foregroundColor:
                                        colorScheme.onErrorContainer,
                                  ),
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: const Text(
                                    '重试',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                  onPressed: () => _askAi(retryPrompt),
                                ),
                              ],
                            ],
                          ),
                        );
                      }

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
                            color: colorScheme.outlineVariant.withValues(
                              alpha: 0.4,
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: .start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.auto_awesome,
                                  size: 13,
                                  color: colorScheme.primary,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'AI 伴读',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colorScheme.outline,
                                      fontWeight: theme.bold,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  visualDensity: .compact,
                                  padding: .zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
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
                                videoDurationsSec: durationsMap,
                                videoPartDurationsSec: {
                                  if (meta.pages.isNotEmpty)
                                    meta.bvid: {
                                      for (final p in meta.pages)
                                        if (p.page > 0 && p.duration > 0)
                                          p.page: p.duration,
                                    },
                                },
                                onTapCitation: (seg) => _jumpToTimestamp(
                                  bvid: seg.bvid,
                                  seconds: seg.seconds,
                                  aid: meta.aid,
                                  part: seg.part,
                                  cid: seg.part == null ||
                                          seg.part == widget.part
                                      ? _readResult?.content?.cid
                                      : null,
                                  title: meta.title,
                                  cover: meta.cover,
                                ),
                                onTapUrl: PageUtils.handleWebview,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: .end,
            children: [
              Expanded(
                child: TextField(
                  controller: _aiQuestionCtrl,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: .send,
                  onSubmitted: (_) {
                    if (!_aiLoading && !_isLoadingContent) _askAi();
                  },
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '针对这期视频提问或追问…',
                    border: OutlineInputBorder(
                      borderRadius: .all(.circular(12)),
                    ),
                    contentPadding: .symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _aiLoading
                  ? IconButton.filledTonal(
                      tooltip: '停止生成',
                      icon: const Icon(Icons.stop),
                      onPressed: () => _aiCancelToken?.cancel(),
                    )
                  : IconButton.filled(
                      tooltip: '发送提问',
                      icon: const Icon(Icons.send),
                      onPressed: _isLoadingContent ? null : () => _askAi(),
                    ),
            ],
          ),
        ],
      ),
    );
  }
}
