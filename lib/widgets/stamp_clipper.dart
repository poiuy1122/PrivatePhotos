// 邮票齿孔轮廓：矩形四边各挖一排半圆，白色边框因此变成打孔纸边。
// 真卡片和菜单里的迷你预览共用这份裁剪，齿孔大小可以随卡片缩放。
import 'package:flutter/widgets.dart';

/// 邮票形状：在矩形边缘挖掉一排等距的半圆齿孔。
class StampClipper extends CustomClipper<Path> {
  const StampClipper({this.notch = 2.0, this.spacing = 5.2, this.radius = 1.5});

  /// 每个齿孔半径；必须小于相框白边厚度，否则会啃到照片。
  final double notch;

  /// 齿孔中心距。
  final double spacing;

  /// 外轮廓的圆角。
  final double radius;

  @override
  Path getClip(Size size) {
    final base = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    final holes = Path();
    // 上下两排
    for (var x = spacing / 2; x < size.width; x += spacing) {
      holes.addOval(Rect.fromCircle(center: Offset(x, 0), radius: notch));
      holes.addOval(
        Rect.fromCircle(center: Offset(x, size.height), radius: notch),
      );
    }
    // 左右两排
    for (var y = spacing / 2; y < size.height; y += spacing) {
      holes.addOval(Rect.fromCircle(center: Offset(0, y), radius: notch));
      holes.addOval(
        Rect.fromCircle(center: Offset(size.width, y), radius: notch),
      );
    }
    return Path.combine(PathOperation.difference, base, holes);
  }

  @override
  bool shouldReclip(StampClipper oldClipper) =>
      oldClipper.notch != notch ||
      oldClipper.spacing != spacing ||
      oldClipper.radius != radius;
}
