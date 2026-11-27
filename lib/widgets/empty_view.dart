// 统一的空状态视图：渐变圆底图标 + 标题 + 可选说明 + 可选按钮组。
//
// 各页面在列表为空时使用（图片页、相册内、收藏、最近删除、搜索结果等），
// 保证「空」这件事在全局看起来一致。
//
// 取舍：外层套 SingleChildScrollView，横屏或大字号时内容仍可滚动、不会
// 溢出；按钮用 Wrap 而不是 Row，多个按钮时可以自然换行。
import 'package:material_ui/material_ui.dart';

/// 统一的空状态视图
class EmptyView extends StatelessWidget {
  const EmptyView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actions = const <Widget>[],
    this.compact = false,
  });

  /// 渐变圆底里的大图标
  final IconData icon;

  /// 主标题，一句话说明「为什么这里为空」
  final String title;

  /// 可选说明，补充下一步能做什么
  final String? message;

  /// 可选按钮组（导入、返回等），按传入顺序排
  final List<Widget> actions;

  /// 紧凑模式：图标与留白缩小，用于弹层/详情页里的空状态
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      // 内容少时居中；字号放大或横屏时仍可滚动，不会溢出
      child: SingleChildScrollView(
        // 左右 32：窄屏上文字不贴边，单行长度也可控
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              // 常规 96、紧凑 72：整页有空间就画大些，弹层里要省高度
              width: compact ? 72 : 96,
              height: compact ? 72 : 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  // 主色 16% + 三色 12%：淡淡的斜向渐变，不抢图标
                  colors: [
                    scheme.primary.withValues(alpha: 0.16),
                    scheme.tertiary.withValues(alpha: 0.12),
                  ],
                ),
              ),
              // 图标约为圆底的 45%：撑不满，又不显得小
              child: Icon(icon, size: compact ? 34 : 44, color: scheme.primary),
            ),
            // 圆底与标题的间距：紧凑 16 / 常规 22
            SizedBox(height: compact ? 16 : 22),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (message != null) ...[
              // 标题与说明属于同一组信息，只隔 8px
              const SizedBox(height: 8),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  // 1.5 行高：多行说明读起来不挤
                  height: 1.5,
                ),
              ),
            ],
            if (actions.isNotEmpty) ...[
              // 按钮组与正文再拉开 22px，层次上分开
              const SizedBox(height: 22),
              Wrap(
                alignment: WrapAlignment.center,
                // 横向 12、换行 10：多按钮时行距略小于列距，更像一组
                spacing: 12,
                runSpacing: 10,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
