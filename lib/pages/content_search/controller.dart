import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/list.dart';
import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';
import 'package:PiliPlus/pages/content_search/models/cached_content.dart';
import 'package:PiliPlus/pages/content_search/models/llm_config.dart';
import 'package:PiliPlus/pages/content_search/models/search_options.dart';
import 'package:PiliPlus/pages/content_search/models/search_result.dart';
import 'package:PiliPlus/pages/content_search/services/content_bili_api.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_cache.dart';
import 'package:PiliPlus/pages/content_search/services/content_search_engine.dart';
import 'package:PiliPlus/pages/content_search/services/fetch_scheduler.dart';
import 'package:PiliPlus/pages/content_search/services/llm_service.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ContentSearchController extends GetxController {
  ContentSearchController({
    ContentSearchEngine? engine,
    ContentSearchCache? cache,
    LlmService? llmService,
  }) : cache = cache ?? ContentSearchCache(),
       llmService = llmService ?? LlmService(),
       _engineOverride = engine;

  final ContentSearchCache cache;
  final LlmService llmService;
  final ContentSearchEngine? _engineOverride;
  late final ContentSearchEngine engine =
      _engineOverride ??
      ContentSearchEngine(
        api: const PiliContentBiliApi(),
        cache: cache,
        onRefreshWbiKeys: PiliContentBiliApi.invalidateWbiCache,
      );

  final queryController = TextEditingController();
  final scopeTargetController = TextEditingController();
  final matchPatternController = TextEditingController();
  final aiQuestionController = TextEditingController();
  final Map<ContentSearchScope, String> _scopeTargets = {};

  final Rx<ContentSearchScope> scope = ContentSearchScope.all.obs;
  final RxSet<ContentSource> sources = <ContentSource>{...ContentSource.all}.obs;
  final RxBool isRegex = false.obs;
  final RxBool cacheOnly = false.obs;
  final RxBool includeAllParts = false.obs;
  final RxBool summaryFallbackOnly = false.obs;
  final RxInt concurrency = 3.obs;
  final RxInt candidateLimit = 20.obs;
  final Rx<ArchiveFilterType> order = ArchiveFilterType.totalrank.obs;
  final Rx<VideoDurationType> duration = VideoDurationType.all.obs;
  final Rx<ContentFetchAccountSelection> accountSelection =
      const ContentFetchAccountSelection.main().obs;

  final Rx<LlmConfig> llmConfig = const LlmConfig().obs;
  final RxList<FavFolderInfo> favFolders = <FavFolderInfo>[].obs;
  final RxBool isLoadingFavFolders = false.obs;
  final RxBool showAdvanced = false.obs;

  final RxBool isSearching = false.obs;
  final Rxn<ContentSearchProgress> progress = Rxn<ContentSearchProgress>();
  final Rxn<ContentSearchReport> report = Rxn<ContentSearchReport>();
  final Rx<CacheStats> cacheStats = const CacheStats(
    metaCount: 0,
    contentCount: 0,
    approxBytes: 0,
  ).obs;

  final RxBool aiLoading = false.obs;
  final RxString aiAnswer = ''.obs;
  final RxString aiError = ''.obs;
  final RxList<AiChatTurn> aiMessages = <AiChatTurn>[].obs;
  final RxList<String> availableModels = <String>[].obs;
  final RxBool isFetchingModels = false.obs;

  FetchScheduler? _activeScheduler;
  CancelToken? _aiCancelToken;
  int _favFoldersRequestSeq = 0;
  int _aiSessionSeq = 0;
  int _aiRequestSeq = 0;

  @override
  void onInit() {
    super.onInit();
    final initialKeyword = Get.parameters['keyword']?.trim() ?? '';
    if (initialKeyword.isNotEmpty) {
      queryController.text = initialKeyword;
    }

    final savedConcurrency =
        GStorage.setting.get(
          SettingBoxKey.contentSearchConcurrency,
          defaultValue: 3,
        ) as int;
    concurrency.value = savedConcurrency.clamp(1, 5);

    final savedAccount =
        GStorage.setting.get(SettingBoxKey.contentSearchAccountMid) as String?;
    accountSelection.value =
        ContentFetchAccountSelection.fromStorageValue(savedAccount);

    llmConfig.value = LlmConfig.loadFromBox(
      GStorage.setting,
      secretBox: GStorage.contentSearchSecrets,
    );
    refreshCacheStats();
    if (scope.value == .fav && accountSelection.value.mode != .anonymous) {
      loadUserFavFolders();
    }
  }

  @override
  void onClose() {
    _activeScheduler?.cancel();
    _aiCancelToken?.cancel();
    queryController.dispose();
    scopeTargetController.dispose();
    matchPatternController.dispose();
    aiQuestionController.dispose();
    super.onClose();
  }

  List<LoginAccount> get loggedInAccounts => Accounts.account.values.toList();

  String get currentAccountLabel {
    final sel = accountSelection.value;
    return switch (sel.mode) {
      .main =>
        Accounts.main.isLogin ? '主账号 (${Accounts.main.mid})' : '主账号 (未登录)',
      .anonymous => '匿名模式 (无字幕/AI总结)',
      .specific =>
        loggedInAccounts.any((a) => a.mid == sel.mid)
            ? '指定小号 (${sel.mid})'
            : '指定小号已失效 (将按匿名处理)',
    };
  }

  Map<String, int> get knownVideoDurationsSec {
    final map = <String, int>{};
    final current = report.value;
    if (current == null) return map;
    for (final item in current.results) {
      if (item.duration > 0) {
        map[item.bvid] = item.duration;
      }
    }
    return map;
  }

  Map<String, Map<int, int>> get knownVideoPartDurationsSec {
    final map = <String, Map<int, int>>{};
    final current = report.value;
    if (current == null) return map;
    for (final item in current.results) {
      final pages = item.meta?.pages;
      if (pages == null || pages.isEmpty) continue;
      final byPart = <int, int>{};
      for (final p in pages) {
        if (p.page > 0 && p.duration > 0) {
          byPart[p.page] = p.duration;
        }
      }
      if (byPart.isNotEmpty) {
        map[item.bvid] = byPart;
      }
    }
    return map;
  }

  void refreshCacheStats() {
    try {
      cacheStats.value = cache.getStats();
    } catch (_) {}
  }

  Future<void> loadUserFavFolders() async {
    final selection = accountSelection.value;
    final reqSeq = ++_favFoldersRequestSeq;
    if (selection.mode == .anonymous) {
      favFolders.clear();
      isLoadingFavFolders.value = false;
      return;
    }
    isLoadingFavFolders.value = true;
    try {
      final folders = await PiliContentBiliApi.fetchFavFolders(
        accountSelection: selection,
      );
      if (isClosed || reqSeq != _favFoldersRequestSeq) return;
      favFolders.assignAll(folders);
    } catch (_) {
    } finally {
      if (!isClosed && reqSeq == _favFoldersRequestSeq) {
        isLoadingFavFolders.value = false;
      }
    }
  }

  void selectScope(ContentSearchScope next) {
    final current = scope.value;
    if (current == next) return;
    if (current.needsTarget) {
      _scopeTargets[current] = scopeTargetController.text;
    }
    scope.value = next;
    if (next.needsTarget) {
      scopeTargetController.text = _scopeTargets[next] ?? '';
    }
    if (next == .fav &&
        favFolders.isEmpty &&
        accountSelection.value.mode != .anonymous) {
      loadUserFavFolders();
    }
  }

  void toggleSource(ContentSource source) {
    if (sources.contains(source)) {
      if (sources.length > 1) {
        sources.remove(source);
      } else {
        SmartDialog.showToast('至少保留一个数据源');
      }
    } else {
      sources.add(source);
    }
  }

  Future<void> setConcurrency(int value) async {
    final clamped = value.clamp(1, 5);
    concurrency.value = clamped;
    await GStorage.setting.put(
      SettingBoxKey.contentSearchConcurrency,
      clamped,
    );
  }

  Future<void> setAccountSelection(
    ContentFetchAccountSelection selection,
  ) async {
    final changed = accountSelection.value != selection;
    accountSelection.value = selection;
    await GStorage.setting.put(
      SettingBoxKey.contentSearchAccountMid,
      selection.toStorageValue(),
    );
    if (!changed) return;

    _favFoldersRequestSeq++;
    favFolders.clear();
    isLoadingFavFolders.value = false;
    _scopeTargets.remove(ContentSearchScope.fav);
    if (scope.value == .fav) {
      scopeTargetController.clear();
    }
    clearAiChat();
    if (scope.value == .fav && selection.mode != .anonymous) {
      loadUserFavFolders();
    }
  }

  Future<void> saveLlmConfig(LlmConfig config) async {
    final switchedService = !llmConfig.value.hasSameServiceTarget(config);
    llmConfig.value = config;
    await config.saveToBox(
      GStorage.setting,
      secretBox: GStorage.contentSearchSecrets,
    );
    if (switchedService && (aiMessages.isNotEmpty || aiLoading.value)) {
      clearAiChat();
      SmartDialog.showToast('已切换 AI 服务并开启新对话');
    } else {
      SmartDialog.showToast('已保存 AI 配置');
    }
  }

  Future<void> fetchModelsFor(LlmConfig config) async {
    if (isFetchingModels.value) return;
    isFetchingModels.value = true;
    try {
      final list = await llmService.listModels(config);
      availableModels.assignAll(list);
      SmartDialog.showToast(
        list.isEmpty ? '连接成功，未返回模型列表' : '已获取 ${list.length} 个模型',
      );
    } catch (e) {
      SmartDialog.showToast('获取模型失败: $e');
    } finally {
      isFetchingModels.value = false;
    }
  }

  Future<void> pruneCache() async {
    final removed = await cache.pruneExpired();
    refreshCacheStats();
    SmartDialog.showToast('已清理 $removed 条过期或损坏缓存');
  }

  Future<void> clearCache() async {
    await cache.clearAll();
    refreshCacheStats();
    SmartDialog.showToast('已清空全部内容层缓存');
  }

  ContentSearchOptions buildOptions() {
    final matchOverride = matchPatternController.text.trim();
    return ContentSearchOptions(
      query: queryController.text.trim(),
      matchPattern: matchOverride.isNotEmpty ? matchOverride : null,
      scope: scope.value,
      scopeTarget: scopeTargetController.text.trim(),
      sources: {...sources},
      isRegex: isRegex.value,
      cacheOnly: cacheOnly.value,
      includeAllParts: includeAllParts.value,
      candidateLimit: candidateLimit.value,
      maxPages: candidateLimit.value > 20 ? 3 : 2,
      concurrency: concurrency.value,
      order: order.value,
      duration: duration.value,
      summaryFallbackOnly: summaryFallbackOnly.value,
      accountSelection: accountSelection.value,
    );
  }

  Future<void> startSearch() async {
    if (isSearching.value) return;
    final options = buildOptions();
    if (options.effectiveMatchPattern.isEmpty) {
      SmartDialog.showToast('请输入搜索关键词或匹配表达式');
      return;
    }
    if (options.cacheOnly &&
        (options.scope == .up || options.scope == .bvids) &&
        options.scopeTarget.isEmpty) {
      SmartDialog.showToast('请输入${options.scope.label}目标');
      return;
    }
    if (!options.cacheOnly &&
        options.scope.needsTarget &&
        options.scopeTarget.isEmpty) {
      SmartDialog.showToast('请输入${options.scope.label}目标');
      return;
    }
    if (!options.cacheOnly &&
        options.scope == .all &&
        options.query.isEmpty) {
      SmartDialog.showToast('全站搜索请输入搜索关键词');
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    clearAiChat();
    isSearching.value = true;
    progress.value = null;
    report.value = null;

    final scheduler = FetchScheduler(
      maxConcurrency: options.effectiveConcurrency,
      requestBudget: options.requestBudget,
      onRefreshWbiKeys: PiliContentBiliApi.invalidateWbiCache,
    );
    _activeScheduler = scheduler;

    try {
      final result = await engine.search(
        options,
        onProgress: (p) => progress.value = p,
        schedulerOverride: scheduler,
      );
      report.value = result;
      refreshCacheStats();
      if (result.stoppedReason != null) {
        SmartDialog.showToast(result.stoppedReason!.label);
      }
    } catch (e) {
      SmartDialog.showToast('检索异常: $e');
    } finally {
      _activeScheduler = null;
      isSearching.value = false;
    }
  }

  void stopSearch() {
    _activeScheduler?.cancel();
  }

  Future<SingleVideoReadResult> readVideo(String bvid, {int part = 1}) {
    return engine.readSingleVideo(
      bvid,
      part: part,
      accountSelection: accountSelection.value,
    );
  }

  void clearAiChat() {
    _aiSessionSeq++;
    _aiCancelToken?.cancel();
    _aiCancelToken = null;
    aiLoading.value = false;
    aiAnswer.value = '';
    aiError.value = '';
    aiMessages.clear();
  }

  Future<void> askAi({String? question}) async {
    final currentReport = report.value;
    if (currentReport == null || currentReport.results.isEmpty) {
      SmartDialog.showToast('请先执行检索并获得命中结果');
      return;
    }
    final q = (question ?? aiQuestionController.text).trim();
    if (q.isEmpty) {
      SmartDialog.showToast('请输入想让 AI 综合回答的问题');
      return;
    }
    final priorHistory = aiMessages.toList();
    aiQuestionController.clear();
    _aiCancelToken?.cancel();
    final cancelToken = CancelToken();
    _aiCancelToken = cancelToken;
    final sessionSeq = _aiSessionSeq;
    final reqSeq = ++_aiRequestSeq;

    aiMessages.add(
      AiChatTurn(
        role: .user,
        content: q,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    aiLoading.value = true;
    aiError.value = '';

    try {
      final answer = await llmService.ask(
        config: llmConfig.value,
        question: q,
        results: currentReport.results,
        history: priorHistory,
        cancelToken: cancelToken,
      );
      if (isClosed ||
          sessionSeq != _aiSessionSeq ||
          reqSeq != _aiRequestSeq ||
          cancelToken.isCancelled) {
        return;
      }
      aiAnswer.value = answer;
      aiMessages.add(
        AiChatTurn(
          role: .assistant,
          content: answer,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (e) {
      if (isClosed ||
          sessionSeq != _aiSessionSeq ||
          reqSeq != _aiRequestSeq ||
          cancelToken.isCancelled) {
        return;
      }
      final errText = e.toString();
      aiError.value = errText;
      aiMessages.add(
        AiChatTurn(
          role: .assistant,
          content: '',
          error: errText,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } finally {
      if (!isClosed &&
          sessionSeq == _aiSessionSeq &&
          reqSeq == _aiRequestSeq) {
        if (_aiCancelToken == cancelToken) {
          _aiCancelToken = null;
        }
        aiLoading.value = false;
      }
    }
  }

  void cancelAi() {
    _aiCancelToken?.cancel();
  }

  Future<VideoPageMeta?> _pickPartSheet(CachedVideoMeta meta) async {
    final ctx = Get.context;
    if (ctx == null) return null;
    return showModalBottomSheet<VideoPageMeta>(
      context: ctx,
      useSafeArea: true,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Padding(
              padding: const .fromLTRB(16, 14, 16, 8),
              child: Text(
                '该视频有 ${meta.pages.length} 个分 P，请选择要跳转的分 P',
                style: Theme.of(sheetCtx).textTheme.titleSmall,
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: meta.pages.length,
                itemBuilder: (_, idx) {
                  final p = meta.pages[idx];
                  return ListTile(
                    dense: true,
                    title: Text(
                      'P${p.page}${p.part.isNotEmpty ? " · ${p.part}" : ""}',
                      maxLines: 1,
                      overflow: .ellipsis,
                    ),
                    onTap: () => Navigator.of(sheetCtx).pop(p),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> jumpToVideo({
    required String bvid,
    int? aid,
    int? cid,
    int? part,
    int? progressMs,
    String? title,
    String? cover,
    Dimension? dimension,
  }) async {
    var resolvedCid = cid;
    var resolvedDim = dimension;
    var resolvedAid = aid;
    var resolvedTitle = title;
    var resolvedCover = cover;

    final meta = cache.getMeta(bvid);
    if (meta != null) {
      if (resolvedCid == null || resolvedCid <= 0) {
        if (part != null && part > 0) {
          resolvedCid = meta.pages
              .firstWhereOrNull((p) => p.page == part)
              ?.cid;
        } else if (meta.pages.length > 1) {
          // Try disambiguating using hits near progressMs from the active report.
          final targetSec = progressMs != null ? progressMs / 1000.0 : null;
          final matchingCids = <int>{};
          final currentRes = report.value?.results
              .firstWhereOrNull((r) => r.bvid == bvid);
          if (targetSec != null && currentRes != null) {
            for (final h in currentRes.hits) {
              if (h.cid > 0 &&
                  h.fromSec != null &&
                  (h.fromSec! - targetSec).abs() <= 15) {
                matchingCids.add(h.cid);
              }
            }
          }
          if (matchingCids.length == 1) {
            resolvedCid = matchingCids.first;
          } else {
            final picked = await _pickPartSheet(meta);
            if (picked == null) return;
            resolvedCid = picked.cid;
          }
        } else {
          resolvedCid = meta.pages.firstOrNull?.cid;
        }
      }
      resolvedDim ??= meta.toDimension(resolvedCid);
      resolvedAid ??= meta.aid;
      resolvedTitle ??= meta.title;
      resolvedCover ??= meta.cover;
    }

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
      cover: resolvedCover,
      title: resolvedTitle,
      progress: progressMs,
      dimension: resolvedDim,
    );
  }
}
