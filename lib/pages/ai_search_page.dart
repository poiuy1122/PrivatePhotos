// 以文搜图：输入一句描述，按 EmbeddingGemma 2 的文本向量检索全部媒体。
//
// 进入页面先显示可浏览的媒体网格，搜索栏固定在底部；相册与类型胶囊
// 同时限定检索范围。标题栏与 Scaffold 由 AiQueryView 统一提供。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_ai.dart';
import '../services/ai/embedding_gemma_service.dart';
import '../services/gallery_repository.dart';
import '../widgets/ai/ai_query_view.dart';
import '../widgets/page_backdrop.dart';

/// 以文搜图页面。
class AiSearchPage extends StatelessWidget {
  const AiSearchPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.read<GalleryRepository>();
    final service = context.read<EmbeddingGemmaService>();
    final s = AppStrings.of(context);
    return PageBackdrop(
      setting: repo.backgroundSetting,
      child: AiQueryView(
        title: s.aiTextSearchTitle,
        service: service,
        hintText: s.aiTextSearchHint,
        emptyTitle: s.aiTextSearchEmptyTitle,
        emptyMessage: s.aiTextSearchEmptyMessage,
      ),
    );
  }
}
