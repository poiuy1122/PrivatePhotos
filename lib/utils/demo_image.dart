// 开发者测试用的演示图片：运行时用 Canvas 画一张渐变海报，再编码成 PNG。
//
// 为什么不在 assets 里塞十几张示例照片：
// 1. 种子数据只需要「颜色和比例各不相同」，不需要真实照片；
// 2. 运行时生成不增加安装包体积，也不依赖外部文件；
// 3. 每张图的宽高、编号与配色都由参数决定，测试瀑布流 / 相册卡片时
//    比固定素材更容易覆盖极端比例。
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../l10n/app_strings.dart';
import '../l10n/strings_data.dart';

/// 生成一张演示 PNG 的字节与尺寸。
///
/// [index] 同时决定配色和画面中央的大号数字（从 1 开始显示）。
/// 调用方负责写文件；这里不做任何 I/O。
Future<({List<int> bytes, int width, int height})> renderDemoPngBytes({
  required int index,
  required int width,
  required int height,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final size = ui.Size(width.toDouble(), height.toDouble());
  final rect = ui.Offset.zero & size;

  final palette = _palettes[index % _palettes.length];
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, <ui.Color>[
        palette.$1,
        palette.$2,
      ]),
  );

  // 固定的随机种子：同一编号每次生成完全一样，截图对比不会闪烁。
  final random = math.Random(20261115 + index);
  final glow = ui.Paint()..style = ui.PaintingStyle.fill;
  for (var i = 0; i < 7; i++) {
    glow.color = const ui.Color(0xFFFFFFFF)
        .withValues(alpha: 0.035 + random.nextDouble() * 0.075);
    canvas.drawCircle(
      ui.Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      ),
      size.shortestSide * (0.08 + random.nextDouble() * 0.30),
      glow,
    );
  }

  // 底部一条半透明压暗带，模拟真实照片的明暗层次。
  canvas.drawRect(
    ui.Rect.fromLTWH(0, size.height * 0.78, size.width, size.height * 0.22),
    ui.Paint()..color = const ui.Color(0x00000000).withValues(alpha: 0.10),
  );

  final builder =
      ui.ParagraphBuilder(ui.ParagraphStyle(textAlign: ui.TextAlign.center))
        ..pushStyle(
          ui.TextStyle(
            color: const ui.Color(0xFFFFFFFF),
            fontSize: size.shortestSide * 0.26,
            fontWeight: ui.FontWeight.w700,
          ),
        )
        ..addText('${index + 1}');
  final paragraph = builder.build()
    ..layout(ui.ParagraphConstraints(width: size.width));
  canvas.drawParagraph(
    paragraph,
    ui.Offset(0, (size.height - paragraph.height) / 2),
  );

  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw StateError(AppStrings.current.dataDemoImageEncodeFailed);
    }
    return (bytes: data.buffer.asUint8List(), width: width, height: height);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// 一组冷暖对比明显的渐变，按编号循环使用。
const List<(ui.Color, ui.Color)> _palettes = <(ui.Color, ui.Color)>[
  (ui.Color(0xFF1B2A4A), ui.Color(0xFF3E6D8E)),
  (ui.Color(0xFF3B1F2B), ui.Color(0xFFB56B6B)),
  (ui.Color(0xFF173F35), ui.Color(0xFF6FA58B)),
  (ui.Color(0xFF2B2350), ui.Color(0xFF8A7BC8)),
  (ui.Color(0xFF4A2E17), ui.Color(0xFFD19A5B)),
  (ui.Color(0xFF163B4D), ui.Color(0xFF63B4C9)),
  (ui.Color(0xFF3C2A45), ui.Color(0xFFAF7BA9)),
  (ui.Color(0xFF243018), ui.Color(0xFF94B36A)),
];
