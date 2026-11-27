// 相册卡片的照片排版：只算「每张照片摆在哪、多大、转多少度」。
//
// 位置在 utils 层，albums_page 负责把结果画成照片，more 菜单里的迷你
// 预览也用同一份结果，所以预览和真卡片不会各写一套。关键取舍：
// 1. 坐标一律用单位正方形（0~1）：乘上图片区边长就是像素，列数变化时
//    排版本身不用重算，只需换一个乘数。
// 2. 看起来随机的样式全部由 cardKey 派生的种子决定：同一张卡片每次重建
//    都长一样，不同卡片又各不相同，不会每帧乱跳。
// 3. 每种样式都同时给出静止 / 按住两套摆法：卡片只做补间，照片可以
//    任意旋转、平移到卡片的任何位置，不再局限于中心。
import 'dart:math' as math;

import 'package:flutter/widgets.dart' show Offset;

import '../services/gallery_repository.dart' show AlbumCardStyle;

/// 一张照片在卡片图片区里的摆法。
///
/// [center] 与 [width] / [height] 都以图片区边长为 1：[center] 是照片
/// 中心点，`(0.5, 0.5)` 就是正中间；`0.5 ± 0.5` 可以碰到边缘。
/// [turns] 是旋转圈数（1 = 360°，正数顺时针）。
class AlbumCardPrint {
  const AlbumCardPrint({
    required this.photoIndex,
    required this.center,
    required this.width,
    required this.height,
    required this.turns,
    required this.pressedCenter,
    required this.pressedWidth,
    required this.pressedHeight,
    required this.pressedTurns,
    this.skewX = 0,
    this.skewY = 0,
    this.pressedSkewX = 0,
    this.pressedSkewY = 0,
    this.isCover = false,
    this.polaroid = false,
    this.film = false,
    this.vinyl = false,
    this.stamp = false,
  });

  /// 照片下标：0 是封面，1..N 对应相册照片列表里的其它照片。
  ///
  /// 下标必须互不重复：[AlbumCardPrint] 的调用方用它当 widget key，
  /// 这样换风格、按压时每张照片的身份不会错位。
  final int photoIndex;

  /// 静止时的中心点（单位坐标）。
  final Offset center;

  /// 静止时的宽高（相对图片区边长）。
  final double width;
  final double height;

  /// 静止时的旋转圈数。
  final double turns;

  /// 静止时的斜切系数（x 随 y、y 随 x 的剪切量）。
  ///
  /// 立方体风格的顶面和右面用它们变成平行四边形；其它样式保持 0。
  final double skewX;
  final double skewY;

  /// 按住时展开到的位置、尺寸、角度与斜切；
  /// 不动的层复制静止值即可。
  final Offset pressedCenter;
  final double pressedWidth;
  final double pressedHeight;
  final double pressedTurns;
  final double pressedSkewX;
  final double pressedSkewY;

  /// 封面层：始终最后绘制，空相册时画主题色占位图。
  final bool isCover;

  /// 拍立得相框：底部留白更宽。
  final bool polaroid;

  /// 胶片相框：深色边 + 齿孔，横向照片。
  final bool film;

  /// 黑胶相框：黑色圆唱片 + 中央圆形照片标签。
  final bool vinyl;

  /// 邮票相框：白色齿孔边。
  final bool stamp;
}

/// 由卡片 key 生成稳定的排版种子。
///
/// 用 FNV 风格的逐字符乘法而不是 String.hashCode：后者在不同运行 /
/// 不同平台上没有稳定性承诺，而卡片摆法应该重启前后保持一致。
int albumCardSeed(String cardKey) {
  var hash = 0x811c9dc5;
  for (final unit in cardKey.codeUnits) {
    hash = (hash ^ unit) * 0x01000193;
    hash &= 0x7fffffff;
  }
  return hash;
}

/// 计算一种样式下的照片摆法，返回顺序就是绘制顺序（越靠后越靠前）。
///
/// [backPhotoCount] 是封面之外的照片数量，由调用方决定；应用层按每张
/// 卡片的图片数量设置传入（含封面最多 13 张），排版引擎本身不做截断。
/// 始终至少有一层封面，所以空相册也能画出占位照片。
/// [seed] 取 [albumCardSeed]，同一种子得到完全一样的摆法。
List<AlbumCardPrint> albumCardPrints(
  AlbumCardStyle style, {
  required int backPhotoCount,
  required int seed,
}) {
  final backs = backPhotoCount < 0 ? 0 : backPhotoCount;
  return switch (style) {
    AlbumCardStyle.classic => const <AlbumCardPrint>[],
    AlbumCardStyle.stacked => _stacked(backs, seed),
    AlbumCardStyle.fan => _fan(backs, seed),
    AlbumCardStyle.scatter => _scatter(backs, seed),
    AlbumCardStyle.collage => _collage(backs, seed),
    AlbumCardStyle.film => _film(backs, seed),
    AlbumCardStyle.carousel => _carousel(backs, seed),
    AlbumCardStyle.staircase => _staircase(backs, seed),
    AlbumCardStyle.spiral => _spiral(backs, seed),
    AlbumCardStyle.cube => _cube(backs, seed),
    AlbumCardStyle.waterfall => _waterfall(backs, seed),
    AlbumCardStyle.accordion => _accordion(backs, seed),
    AlbumCardStyle.focusGrid => _focusGrid(backs, seed),
    AlbumCardStyle.vinyl => _vinyl(backs, seed),
    AlbumCardStyle.stamp => _stamp(backs, seed),
    AlbumCardStyle.windowsFolder => _windowsFolder(backs, seed),
  };
}

/// 稳定的 0..1 噪声。
///
/// 不用 dart:math 的 Random：排版的每次重建都要重新算一遍，用带种子的
/// Random 也行，但每次 new 一个对象反而更重；这里直接做整数混合。
double _noise(int seed, int index, int salt) {
  var value = seed ^ ((index + 1) * 0x9e3779b1) ^ ((salt + 1) * 0x85ebca77);
  value &= 0x7fffffff;
  value = (value ^ (value >> 13)) * 0x5bd1e995;
  value &= 0x7fffffff;
  value ^= value >> 15;
  return (value & 0xffffff) / 0xffffff;
}

/// [_noise] 的 -1..1 版本，用来做左右 / 正负对称的随机偏移。
double _signed(int seed, int index, int salt) =>
    _noise(seed, index, salt) * 2 - 1;

/// 数值夹在 [low]..[high]；单独包一层是为了顺手把 num 转成 double。
double _clamp(double value, double low, double high) =>
    value < low ? low : (value > high ? high : value);

/// 层叠：所有照片随手叠成一摞，越底层越偏、越转，像放在桌上的照片堆。
///
/// 每层的偏移半径随深度增加，最深一层可以离开中心约 0.1 个卡片宽；
/// 按住时半径放大到 2.2 倍、角度也张开，整摞「散开」。
List<AlbumCardPrint> _stacked(int backCount, int seed) {
  final prints = <AlbumCardPrint>[];
  // 从最底层开始画，封面最后画，保证封面始终在最上面。
  for (var j = backCount - 1; j >= 0; j--) {
    final depth = j + 1;
    // 底层比上层小一点，形成纸张堆的层次感；底部不会小于 0.62。
    final size = _clamp(0.86 - 0.012 * depth, 0.62, 0.86);
    final direction = _noise(seed, j, 11) * math.pi * 2;
    // 偏移半径随深度缓慢增长，但最高只到 0.07，避免盖住底部文字。
    final radius = math.min(0.010 + 0.009 * j, 0.07);
    final dx = math.cos(direction) * radius;
    final dy = math.sin(direction) * radius;
    final turns = _signed(seed, j, 12) * 0.030 + (j.isEven ? 0.008 : -0.008);
    prints.add(
      AlbumCardPrint(
        photoIndex: j + 1,
        center: Offset(0.5 + dx, 0.5 + dy),
        width: size,
        height: size,
        turns: turns,
        // 展开时偏移约 2.2 倍；多出来的角会短暂压到卡片边缘，这正是
        // 「照片被拨开」的动感来源。
        pressedCenter: Offset(0.5 + dx * 2.2, 0.5 + dy * 2.2),
        pressedWidth: _clamp(size + 0.03, 0.62, 0.94),
        pressedHeight: _clamp(size + 0.03, 0.62, 0.94),
        pressedTurns: turns * 1.7 + _signed(seed, j, 13) * 0.012,
      ),
    );
  }
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.5, 0.5),
      width: 0.90,
      height: 0.90,
      // 固定带一点倾斜（-0.02~-0.004 圈），避免随机值恰好为 0
      // 让「按住摆正」的动画看不出变化。
      turns: _signed(seed, 0, 21) * 0.008 - 0.012,
      pressedCenter: const Offset(0.5, 0.5),
      pressedWidth: 0.93,
      pressedHeight: 0.93,
      pressedTurns: 0,
      isCover: true,
    ),
  );
  return prints;
}

/// 扇形第 [index] 张底照片在扇面里的「槽位」：0、-1、+1、-2、+2…
///
/// 离封面最近的照片排在中间，之后左右交替向外，展开时不会因为照片
/// 数量多就全部挤到一边。
int _fanSlot(int index) {
  if (index == 0) return 0;
  final step = (index + 1) ~/ 2;
  return index.isOdd ? -step : step;
}

/// 扇形：所有照片以底边中点为轴左右摊开，封面竖在正中间。
///
/// 照片数量由调用方决定（应用上限 13 张），角度按槽位均分；照片越多
/// 每张的夹角越小，但外侧几张仍然会露出来。静止时只微微摊开，按住
/// 后扇面几乎张开一倍（0.050→0.100 圈），并整体上抬一点。
List<AlbumCardPrint> _fan(int backCount, int seed) {
  const baseWidth = 0.58;
  const baseHeight = 0.70;
  const pivotY = 0.93;
  const restAngle = 0.050; // 圈数，最外侧约 ±18°
  const pressedAngle = 0.100; // 按住时约 ±36°

  final slots = <int>[for (var j = 0; j < backCount; j++) _fanSlot(j)];
  var maxAbsSlot = 0;
  for (final slot in slots) {
    final abs = slot.abs();
    if (abs > maxAbsSlot) maxAbsSlot = abs;
  }

  // 越靠外的照片应该先画：中间的几张压在外侧上面，扇面才像一整摞。
  final order = List<int>.generate(backCount, (index) => index)
    ..sort((a, b) => slots[b].abs().compareTo(slots[a].abs()));

  final prints = <AlbumCardPrint>[];
  for (final j in order) {
    final slot = slots[j];
    final normalized = maxAbsSlot == 0 ? 0.0 : slot / maxAbsSlot;
    // 每层略小一点，深处照片不会和封面完全同大。
    final shrink = _clamp(1 - 0.018 * j, 0.84, 1.0);
    final width = baseWidth * shrink;
    final height = baseHeight * shrink;
    final turns = normalized * restAngle;
    final radians = turns * math.pi * 2;
    // 以底边中点为轴旋转：中心点跟着转到 (sin,halfheight) 一侧。
    final center = Offset(
      0.5 + math.sin(radians) * height / 2,
      pivotY - math.cos(radians) * height / 2,
    );
    final pressedTurns = normalized * pressedAngle;
    final pressedRadians = pressedTurns * math.pi * 2;
    final pressedHeight = height * 1.03;
    final pressedWidth = width * 1.03;
    final pressedCenter = Offset(
      0.5 + math.sin(pressedRadians) * pressedHeight / 2,
      pivotY - 0.008 - math.cos(pressedRadians) * pressedHeight / 2,
    );
    prints.add(
      AlbumCardPrint(
        photoIndex: j + 1,
        center: center,
        width: width,
        height: height,
        turns: turns,
        pressedCenter: pressedCenter,
        pressedWidth: pressedWidth,
        pressedHeight: pressedHeight,
        pressedTurns: pressedTurns,
        polaroid: true,
      ),
    );
  }

  const coverHeight = baseHeight;
  const coverWidth = baseWidth;
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.5, pivotY - coverHeight / 2),
      width: coverWidth,
      height: coverHeight,
      turns: 0,
      pressedCenter: const Offset(0.5, pivotY - 0.008 - coverHeight * 1.03 / 2),
      pressedWidth: coverWidth * 1.03,
      pressedHeight: coverHeight * 1.03,
      pressedTurns: 0,
      isCover: true,
      polaroid: true,
    ),
  );
  return prints;
}

/// 散落：每张照片用固定噪声撒在卡片各处，旋转角度各不相同；封面
/// 留在中心附近保持辨识度。按住时所有照片以中心为原点向外散开一圈。
List<AlbumCardPrint> _scatter(int backCount, int seed) {
  final prints = <AlbumCardPrint>[];
  for (var j = backCount - 1; j >= 0; j--) {
    final width = 0.34 + _noise(seed, j, 51) * 0.08;
    final height = width * 1.22;
    final x = 0.5 + _signed(seed, j, 52) * 0.21;
    final y = 0.5 + _signed(seed, j, 53) * 0.18;
    final turns = _signed(seed, j, 54) * 0.07;
    prints.add(
      AlbumCardPrint(
        photoIndex: j + 1,
        center: Offset(x, y),
        width: width,
        height: height,
        turns: turns,
        // 按相对中心的位移放大 1.2 倍，得到「炸开」的按压反馈。
        pressedCenter: Offset(0.5 + (x - 0.5) * 1.2, 0.5 + (y - 0.5) * 1.2),
        pressedWidth: width * 1.03,
        pressedHeight: height * 1.03,
        pressedTurns: turns * 1.2,
        polaroid: true,
      ),
    );
  }
  final coverX = 0.5 + _signed(seed, 0, 61) * 0.035;
  final coverY = 0.5 + _signed(seed, 0, 62) * 0.030;
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: Offset(coverX, coverY),
      width: 0.50,
      height: 0.61,
      turns: _signed(seed, 0, 63) * 0.022,
      pressedCenter: Offset(coverX, coverY),
      pressedWidth: 0.52,
      pressedHeight: 0.63,
      pressedTurns: 0,
      isCover: true,
      polaroid: true,
    ),
  );
  return prints;
}

/// 拼贴：所有照片铺成一张略带错位的拼贴墙，靠近中心的格子优先分给
/// 封面。按住时错位和旋转全部收拢，照片滑回整齐的网格。
List<AlbumCardPrint> _collage(int backCount, int seed) {
  final total = backCount + 1;
  final columns = math.max(1, math.sqrt(total).ceil());
  final rows = math.max(1, (total / columns).ceil());
  const area = 0.88;
  final cellWidth = area / columns;
  final cellHeight = area / rows;
  final originX = (1 - area) / 2;
  final originY = (1 - area) / 2;

  // 所有格子按离中心由近到远排序：只取前 total 个，布局自然居中；
  // 最近的一格给封面，其余依次分给后面的照片。
  final cells = <({int col, int row, double distance})>[];
  final centerX = (columns - 1) / 2;
  final centerY = (rows - 1) / 2;
  for (var row = 0; row < rows; row++) {
    for (var col = 0; col < columns; col++) {
      final dx = col - centerX;
      final dy = row - centerY;
      cells.add((col: col, row: row, distance: dx * dx + dy * dy));
    }
  }
  cells.sort((a, b) => a.distance.compareTo(b.distance));
  final used = cells.take(total).toList(growable: false);

  // 按离中心由远到近绘制；封面所在格（used[0]）固定留到最后，
  // 否则格子等距时排序结果可能把封面压在别人下面。
  final drawOrder = List<int>.generate(used.length, (index) => index)
    ..sort((a, b) => used[b].distance.compareTo(used[a].distance));

  AlbumCardPrint buildPrint(int cellIndex) {
    final cell = used[cellIndex];
    final cellCenter = Offset(
      originX + (cell.col + 0.5) * cellWidth,
      originY + (cell.row + 0.5) * cellHeight,
    );
    final jitter = math.min(cellWidth, cellHeight) * 0.07;
    final dx = _signed(seed, cellIndex, 71) * jitter;
    final dy = _signed(seed, cellIndex, 72) * jitter;
    final turns =
        _signed(seed, cellIndex, 73) * 0.05 +
        (cellIndex.isEven ? 0.006 : -0.006);
    return AlbumCardPrint(
      // used[0] 是离中心最近的格子，留给封面；其余依次对应照片 1..N。
      photoIndex: cellIndex,
      center: cellCenter + Offset(dx, dy),
      width: cellWidth * 0.98,
      height: cellHeight * 0.98,
      turns: turns,
      // 按下去时收掉错位与旋转，照片回到整齐的网格里。
      pressedCenter: cellCenter,
      pressedWidth: cellWidth * 0.90,
      pressedHeight: cellHeight * 0.90,
      pressedTurns: 0,
      isCover: cellIndex == 0,
    );
  }

  final prints = <AlbumCardPrint>[
    for (final cellIndex in drawOrder)
      if (cellIndex != 0) buildPrint(cellIndex),
    // 封面最后加，保证永远画在最上面。
    buildPrint(0),
  ];
  return prints;
}

/// 胶片第 [index] 张底照片在带子上的位置：0 是封面，之后 +1、-1、+2、
/// -2…，让封面始终落在带子中间。
double _filmSlot(int backIndex) {
  final step = backIndex ~/ 2 + 1;
  return backIndex.isEven ? step.toDouble() : -step.toDouble();
}

/// 胶片：横向画幅排成一条斜穿卡片的深色胶片，封面在中间；按住时胶片
/// 摆正、格子拉开，像把卷起来的底片摊平。
List<AlbumCardPrint> _film(int backCount, int seed) {
  const restTurns = -0.055; // 约 -19.8°
  const cellWidth = 0.40;
  const cellHeight = 0.28;
  final maxSlot = math.max(1.0, (backCount + 2) / 2);
  final restStep = math.min(0.14, 0.275 / maxSlot);
  final pressedStep = math.min(0.16, 0.30 / maxSlot);
  final radians = restTurns * math.pi * 2;
  final cos = math.cos(radians);
  final sin = math.sin(radians);

  // 先按离封面（t = 0）的远近排好：最远的先画，封面最后。
  final backOrder = List<int>.generate(backCount, (index) => index)
    ..sort((a, b) => _filmSlot(b).abs().compareTo(_filmSlot(a).abs()));

  final prints = <AlbumCardPrint>[];
  for (final j in backOrder) {
    final slot = _filmSlot(j);
    final offset = slot * restStep;
    final pressedOffset = slot * pressedStep;
    final turns = restTurns + _signed(seed, j, 81) * 0.004;
    prints.add(
      AlbumCardPrint(
        photoIndex: j + 1,
        center: Offset(0.5 + cos * offset, 0.5 + sin * offset),
        width: cellWidth,
        height: cellHeight,
        turns: turns,
        pressedCenter: Offset(0.5 + pressedOffset, 0.5),
        pressedWidth: cellWidth * 1.02,
        pressedHeight: cellHeight * 1.02,
        pressedTurns: 0,
        film: true,
      ),
    );
  }
  // 封面也放在带子里，但画在所有底片之上。
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.5, 0.5),
      width: cellWidth,
      height: cellHeight,
      turns: restTurns,
      pressedCenter: const Offset(0.5, 0.5),
      pressedWidth: cellWidth * 1.02,
      pressedHeight: cellHeight * 1.02,
      pressedTurns: 0,
      isCover: true,
      film: true,
    ),
  );
  return prints;
}

/// 环形：底照片围成一圈椭圆，封面在中心。按住时整圈转 0.08 圈并向外
/// 扩 10%，每张照片也跟着圈一起转。
List<AlbumCardPrint> _carousel(int backCount, int seed) {
  const radiusX = 0.29;
  const radiusY = 0.24;
  const width = 0.28;
  const height = 0.34;
  const pressSpin = 0.08; // 圈数
  final count = math.max(backCount, 1);
  // 起点固定朝上偏左：只有一张底照片时也能从封面上方露出来。
  final phase = -math.pi / 2 + _noise(seed, 0, 91) * 0.5;

  final prints = <AlbumCardPrint>[];
  for (var j = backCount - 1; j >= 0; j--) {
    final angle = phase + math.pi * 2 * j / count;
    final turns = _signed(seed, j, 92) * 0.012 + (j.isEven ? 0.006 : -0.006);
    final pressedAngle = angle + pressSpin * math.pi * 2;
    prints.add(
      AlbumCardPrint(
        photoIndex: j + 1,
        center: Offset(
          0.5 + math.cos(angle) * radiusX,
          0.5 + math.sin(angle) * radiusY,
        ),
        width: width,
        height: height,
        turns: turns,
        pressedCenter: Offset(
          0.5 + math.cos(pressedAngle) * radiusX * 1.10,
          0.5 + math.sin(pressedAngle) * radiusY * 1.10,
        ),
        pressedWidth: width * 1.03,
        pressedHeight: height * 1.03,
        pressedTurns: turns + pressSpin,
        polaroid: true,
      ),
    );
  }
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.5, 0.5),
      width: 0.54,
      height: 0.64,
      turns: _signed(seed, 0, 93) * 0.010 - 0.010,
      pressedCenter: const Offset(0.5, 0.5),
      pressedWidth: 0.56,
      pressedHeight: 0.66,
      pressedTurns: 0,
      isCover: true,
      polaroid: true,
    ),
  );
  return prints;
}

/// 立方：三张照片组成等距立方体，其余照片先藏在封面后面。
///
/// 顶面 / 右面用斜切变成平行四边形；按住时整个立方体展开成平面网格，
/// 所有照片从封面后面滑出来。几何是固定的，不需要种子。
List<AlbumCardPrint> _cube(int backCount, int seed) {
  final total = backCount + 1;
  const frontSize = 0.50;
  const depthX = 0.18;
  const depthY = 0.18;
  const frontX = 0.41;
  const frontY = 0.58;
  const frontCenter = Offset(frontX, frontY);
  final topCenter = Offset(
    frontX + depthX / 2,
    frontY - frontSize / 2 - depthY / 2,
  );
  final rightCenter = Offset(
    frontX + frontSize / 2 + depthX / 2,
    frontY - depthY / 2,
  );
  // 顶面：宽 s、高 depthY，水平斜切让远边向右上
  final topSkewX = -depthX / depthY;
  // 右面：宽 depthX、高 s，竖直斜切让远边向上
  final rightSkewY = -depthY / depthX;

  // 按住展开成网格
  final columns = total <= 4 ? 2 : 3;
  final rows = (total / columns).ceil();
  const area = 0.88;
  const gap = 0.02;
  final cellWidth = (area - gap * (columns - 1)) / columns;
  final cellHeight = (area - gap * (rows - 1)) / rows;
  Offset gridCenter(int index) {
    final col = index % columns;
    final row = index ~/ columns;
    return Offset(
      0.06 + col * (cellWidth + gap) + cellWidth / 2,
      0.06 + row * (cellHeight + gap) + cellHeight / 2,
    );
  }

  final prints = <AlbumCardPrint>[];
  // 多出来的照片藏在封面后面：尺寸略小于封面，按住时滑到网格里。
  for (var index = total - 1; index >= 3; index--) {
    prints.add(
      AlbumCardPrint(
        photoIndex: index,
        center: frontCenter,
        width: frontSize * 0.94,
        height: frontSize * 0.94,
        turns: 0,
        pressedCenter: gridCenter(index),
        pressedWidth: cellWidth * 0.96,
        pressedHeight: cellHeight * 0.96,
        pressedTurns: 0,
      ),
    );
  }
  if (total > 2) {
    prints.add(
      AlbumCardPrint(
        photoIndex: 2,
        center: rightCenter,
        width: depthX,
        height: frontSize,
        turns: 0,
        skewY: rightSkewY,
        pressedCenter: gridCenter(2),
        pressedWidth: cellWidth * 0.96,
        pressedHeight: cellHeight * 0.96,
        pressedTurns: 0,
      ),
    );
  }
  if (total > 1) {
    prints.add(
      AlbumCardPrint(
        photoIndex: 1,
        center: topCenter,
        width: frontSize,
        height: depthY,
        turns: 0,
        skewX: topSkewX,
        pressedCenter: gridCenter(1),
        pressedWidth: cellWidth * 0.96,
        pressedHeight: cellHeight * 0.96,
        pressedTurns: 0,
      ),
    );
  }
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: frontCenter,
      width: frontSize,
      height: frontSize,
      turns: 0,
      pressedCenter: gridCenter(0),
      pressedWidth: cellWidth * 0.96,
      pressedHeight: cellHeight * 0.96,
      pressedTurns: 0,
      isCover: true,
    ),
  );
  return prints;
}

/// 瀑布墙：按高度差异把照片排进 2~3 列，像瀑布一样高低错落。
///
/// 照片先按固定噪声生成不同高度，再用「放进当前最矮一列」的方式排布；
/// 整面墙缩放到卡片内。按住时所有格子收拢成等高网格，瀑布「落定」。
List<AlbumCardPrint> _waterfall(int backCount, int seed) {
  final total = backCount + 1;
  final columns = total <= 1 ? 1 : (total <= 4 ? 2 : 3);
  const area = 0.90;
  const gap = 0.018;
  final width = (area - gap * (columns - 1)) / columns;

  final heights = <double>[
    for (var index = 0; index < total; index++)
      width *
          (0.95 + _noise(seed, index, 121) * 0.95) *
          (index == 0 ? 1.22 : 1.0),
  ];
  final columnOf = List<int>.filled(total, 0);
  final columnHeights = List<double>.filled(columns, 0);
  for (var index = 0; index < total; index++) {
    var target = 0;
    for (var col = 1; col < columns; col++) {
      if (columnHeights[col] < columnHeights[target]) target = col;
    }
    columnOf[index] = target;
    columnHeights[target] += heights[index] + gap;
  }
  final tallest = columnHeights.reduce(math.max) - gap;
  if (tallest > area) {
    final fit = area / tallest;
    for (var index = 0; index < total; index++) {
      heights[index] *= fit;
    }
  }
  final finalColumnHeights = List<double>.filled(columns, 0);
  for (var index = 0; index < total; index++) {
    finalColumnHeights[columnOf[index]] += heights[index] + gap;
  }
  for (var col = 0; col < columns; col++) {
    finalColumnHeights[col] = math.max(0, finalColumnHeights[col] - gap);
  }
  final wallHeight = finalColumnHeights.reduce(math.max);
  final top = 0.5 - wallHeight / 2;
  final columnTop = List<double>.filled(columns, top);

  // 按住时整理成等高网格（与当前列数一致）
  final rows = (total / columns).ceil();
  final pressedCellWidth = (area - gap * (columns - 1)) / columns;
  final pressedCellHeight = (area - gap * (rows - 1)) / rows;
  Offset pressedCenter(int index) {
    final col = index % columns;
    final row = index ~/ columns;
    return Offset(
      0.05 + col * (pressedCellWidth + gap) + pressedCellWidth / 2,
      0.05 + row * (pressedCellHeight + gap) + pressedCellHeight / 2,
    );
  }

  final built = <int, AlbumCardPrint>{};
  for (var index = 0; index < total; index++) {
    final col = columnOf[index];
    final height = heights[index];
    final centerX = 0.5 + (col - (columns - 1) / 2) * (width + gap);
    final centerY = columnTop[col] + height / 2;
    columnTop[col] += height + gap;
    final turns =
        (index.isEven ? 1.0 : -1.0) * 0.006 + _signed(seed, index, 122) * 0.004;
    built[index] = AlbumCardPrint(
      photoIndex: index,
      center: Offset(centerX, centerY),
      width: width * 0.98,
      height: height * 0.98,
      turns: turns,
      pressedCenter: pressedCenter(index),
      pressedWidth: pressedCellWidth * 0.94,
      pressedHeight: pressedCellHeight * 0.94,
      pressedTurns: 0,
      isCover: index == 0,
    );
  }

  // 封面最后画；其它按相册顺序铺开。
  return <AlbumCardPrint>[
    for (var index = 1; index < total; index++) built[index]!,
    built[0]!,
  ];
}

/// 手风琴：照片从封面开始，沿一条斜纸带依次排开，左右交替折起。
///
/// 静止时纸带被「折短」，只露出每折的一条边；按住时纸带拉长、折角归零，
/// 所有照片滑成一条水平长条。
List<AlbumCardPrint> _accordion(int backCount, int seed) {
  final total = backCount + 1;
  final steps = total > 1 ? total - 1 : 1;
  // 静止时折得紧一些，展开时纸带变长；两种情况都控制在卡片内。
  final restStep = total > 1 ? math.min(0.10, (0.55 - 0.36) / steps) : 0.0;
  final pressedStep = total > 1 ? math.min(0.18, (0.82 - 0.36) / steps) : 0.0;
  const stripTurns = -0.040;
  final stripRadians = stripTurns * math.pi * 2;
  final cos = math.cos(stripRadians);
  final sin = math.sin(stripRadians);

  AlbumCardPrint buildPrint(int index) {
    final t = index - (total - 1) / 2;
    final restOffset = t * restStep;
    final baseCenter = Offset(0.5 + cos * restOffset, 0.5 + sin * restOffset);
    final isCover = index == 0;
    // 封面微向内折，其余左右交替折
    final fold = isCover ? -0.012 : (index.isOdd ? 0.060 : -0.060);
    final turns = fold + _signed(seed, index, 131) * 0.006;
    // 垂直于纸带的小错位，让折痕更明显
    final zigzag = isCover ? 0.0 : (index.isOdd ? 1.0 : -1.0) * 0.012;
    final center = baseCenter + Offset(-sin * zigzag, cos * zigzag);
    final pressedOffset = t * pressedStep;
    final width = isCover ? 0.38 : 0.36;
    final height = isCover ? 0.56 : 0.54;
    return AlbumCardPrint(
      photoIndex: index,
      center: center,
      width: width,
      height: height,
      turns: turns,
      pressedCenter: Offset(0.5 + pressedOffset, 0.5),
      pressedWidth: width + 0.02,
      pressedHeight: height + 0.02,
      pressedTurns: 0,
      isCover: isCover,
    );
  }

  // 从纸带最右端往左画，封面压在最上面。
  return <AlbumCardPrint>[
    for (var index = total - 1; index >= 1; index--) buildPrint(index),
    buildPrint(0),
  ];
}

/// 焦点网格：4×4 网格，中央 2×2 留给封面，其余照片沿外圈均匀铺开。
///
/// 按住时封面放大、周围小图略向里收，形成「把焦点压到封面」的效果。
List<AlbumCardPrint> _focusGrid(int backCount, int seed) {
  final total = backCount + 1;
  const area = 0.90;
  const gap = 0.012;
  final cell = (area - gap * 3) / 4;
  const margin = 0.05;
  final coverSize = cell * 2 + gap;

  // 外圈的 12 个格位；按围绕中心的角度排序，照片少时也能均匀铺开。
  final borderCenter = <Offset>[];
  for (var row = 0; row < 4; row++) {
    for (var col = 0; col < 4; col++) {
      final insideCover = col >= 1 && col <= 2 && row >= 1 && row <= 2;
      if (insideCover) continue;
      borderCenter.add(
        Offset(
          margin + col * (cell + gap) + cell / 2,
          margin + row * (cell + gap) + cell / 2,
        ),
      );
    }
  }
  borderCenter.sort((a, b) {
    final angleA = math.atan2(a.dy - 0.5, a.dx - 0.5);
    final angleB = math.atan2(b.dy - 0.5, b.dx - 0.5);
    return angleA.compareTo(angleB);
  });

  final extras = total - 1;
  final prints = <AlbumCardPrint>[];
  for (var index = 0; index < extras; index++) {
    // 按角度排序后等距取格：照片少也不会挤在同一个方向
    final slotIndex = extras == 0
        ? 0
        : ((index * borderCenter.length) / extras).floor() %
              borderCenter.length;
    final center = borderCenter[slotIndex];
    final turns =
        (index.isEven ? 1.0 : -1.0) * 0.006 + _signed(seed, index, 151) * 0.002;
    prints.add(
      AlbumCardPrint(
        photoIndex: index + 1,
        center: center,
        width: cell * 0.92,
        height: cell * 0.92,
        turns: turns,
        // 向中心收 10%，同时缩到 0.9 倍，把视线让给封面
        pressedCenter: Offset(
          0.5 + (center.dx - 0.5) * 0.90,
          0.5 + (center.dy - 0.5) * 0.90,
        ),
        pressedWidth: cell * 0.82,
        pressedHeight: cell * 0.82,
        pressedTurns: 0,
      ),
    );
  }
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.5, 0.5),
      width: coverSize,
      height: coverSize,
      turns: -0.003,
      pressedCenter: const Offset(0.5, 0.5),
      pressedWidth: coverSize * 1.18,
      pressedHeight: coverSize * 1.18,
      pressedTurns: 0,
      isCover: true,
    ),
  );
  return prints;
}

/// 阶梯堆：封面（主图）居中压在最上层，其余照片沿对角线一级级码在
/// 主图下方，形成一叠向下延伸的台阶。
///
/// 所有底照片都朝右下错开，且纵向错步比横向略大，每一级的中心都落在
/// 主图对角线的下侧：主图上方不会再有照片，主图始终停在卡片正中间。
/// 照片放大到 0.64 × 0.74，照片越多错步自动变密，整叠仍收在卡片内侧。
/// 按住时封面不动，其余照片沿同一条对角线继续拉开并摆正，台阶被抽长。
List<AlbumCardPrint> _staircase(int backCount, int seed) {
  const width = 0.64;
  const height = 0.74;
  // 整叠台阶相对封面最远一级的偏移（静止 / 按住）。横向始终小于纵向，
  // 保证最深一层的中心也在主图对角线下方，不压到主图上方。
  const restReachX = 0.086;
  const restReachY = 0.115;
  const pressedReachX = 0.105;
  const pressedReachY = 0.128;
  final steps = math.max(backCount, 1);
  final restStepX = restReachX / steps;
  final restStepY = restReachY / steps;
  final pressedStepX = pressedReachX / steps;
  final pressedStepY = pressedReachY / steps;
  final prints = <AlbumCardPrint>[];

  // 从最远的一级往封面画：越近的照片越后画，台阶的边才一层层露出来。
  for (var index = backCount; index >= 1; index--) {
    prints.add(
      AlbumCardPrint(
        photoIndex: index,
        // 全部朝右下码放：主图左上方不再有照片，整叠只向下延伸。
        center: Offset(0.5 + index * restStepX, 0.5 + index * restStepY),
        width: width,
        height: height,
        // 统一的轻微倾斜，整叠台阶保持整齐。
        turns: -0.005,
        pressedCenter: Offset(
          0.5 + index * pressedStepX,
          0.5 + index * pressedStepY,
        ),
        pressedWidth: width,
        pressedHeight: height,
        pressedTurns: 0,
      ),
    );
  }
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.5, 0.5),
      width: width,
      height: height,
      turns: -0.006,
      // 按住时主图依旧停在正中间，只轻微放大。
      pressedCenter: const Offset(0.5, 0.5),
      pressedWidth: width * 1.02,
      pressedHeight: height * 1.02,
      pressedTurns: 0,
      isCover: true,
    ),
  );
  return prints;
}

/// 螺旋：照片沿一条从中心向外的螺线排布，封面在中心。
///
/// 按住时螺线向外扩、整体旋转，像把漩涡拧了一下。
List<AlbumCardPrint> _spiral(int backCount, int seed) {
  final m = math.max(backCount, 1);
  final phase = _noise(seed, 0, 231) * math.pi * 2;
  final prints = <AlbumCardPrint>[];
  for (var j = 1; j <= backCount; j++) {
    final t = j / m;
    final radius = 0.08 + 0.24 * t;
    final angle = phase + j * 1.9;
    final width = 0.30 - 0.08 * t;
    final height = width * 1.18;
    final turns = angle / (2 * math.pi) + 0.25 + _signed(seed, j, 232) * 0.010;
    final pressedAngle = angle + 0.10 * 2 * math.pi;
    prints.add(
      AlbumCardPrint(
        photoIndex: j,
        center: Offset(
          0.5 + math.cos(angle) * radius,
          0.5 + math.sin(angle) * radius,
        ),
        width: width,
        height: height,
        turns: turns,
        pressedCenter: Offset(
          0.5 + math.cos(pressedAngle) * (radius + 0.03),
          0.5 + math.sin(pressedAngle) * (radius + 0.03),
        ),
        pressedWidth: width * 1.02,
        pressedHeight: height * 1.02,
        pressedTurns: turns + 0.10,
      ),
    );
  }
  // 外层先画，内层与封面后画
  prints.sort(
    (a, b) => (b.center - const Offset(0.5, 0.5)).distance.compareTo(
      (a.center - const Offset(0.5, 0.5)).distance,
    ),
  );
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.5, 0.5),
      width: 0.40,
      height: 0.48,
      turns: -0.004,
      pressedCenter: const Offset(0.5, 0.5),
      pressedWidth: 0.42,
      pressedHeight: 0.50,
      pressedTurns: 0,
      isCover: true,
    ),
  );
  return prints;
}

/// 黑胶：封面是一张黑色黑胶唱片，其它照片是后面的专辑封套。
///
/// 按住时唱片向右滑出并旋转，后面的封套在左侧展开成一列。
List<AlbumCardPrint> _vinyl(int backCount, int seed) {
  const discSize = 0.64;
  final m = backCount;
  final prints = <AlbumCardPrint>[];
  for (var j = m; j >= 1; j--) {
    final t = m <= 1 ? 0.0 : (j - 1) / (m - 1);
    final restTurns =
        (j.isEven ? 1.0 : -1.0) * 0.018 + _signed(seed, j, 241) * 0.012;
    prints.add(
      AlbumCardPrint(
        photoIndex: j,
        center: Offset(0.47 + j * 0.004, 0.52 + j * 0.004),
        width: 0.38,
        height: 0.38,
        turns: restTurns,
        // 左侧竖向展开成一列封套
        pressedCenter: Offset(0.28 + t * 0.12, 0.22 + t * 0.56),
        pressedWidth: 0.40,
        pressedHeight: 0.40,
        pressedTurns: (t - 0.5) * 0.10,
      ),
    );
  }
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: const Offset(0.60, 0.52),
      width: discSize,
      height: discSize,
      turns: -0.03,
      pressedCenter: const Offset(0.66, 0.50),
      pressedWidth: discSize * 1.03,
      pressedHeight: discSize * 1.03,
      // 唱片滑出后转一大圈
      pressedTurns: 0.35,
      isCover: true,
      vinyl: true,
    ),
  );
  return prints;
}

/// 邮票：照片排成一版带齿孔的邮票，封面在第一格。
///
/// 按住时每张邮票微微掀起、转为不同角度，像要从版张上剥下来。
List<AlbumCardPrint> _stamp(int backCount, int seed) {
  final total = backCount + 1;
  final columns = total == 1 ? 1 : (total <= 4 ? 2 : (total <= 9 ? 3 : 4));
  final rows = (total / columns).ceil();
  const area = 0.90;
  const gap = 0.024;
  final cellWidth = (area - gap * (columns - 1)) / columns;
  final cellHeight = (area - gap * (rows - 1)) / rows;
  final sheetWidth = cellWidth * columns + gap * (columns - 1);
  final sheetHeight = cellHeight * rows + gap * (rows - 1);
  final originX = 0.5 - sheetWidth / 2;
  final originY = 0.5 - sheetHeight / 2;
  final stampWidth = cellWidth * 0.94;
  final stampHeight = cellHeight * 0.94;

  final prints = <AlbumCardPrint>[];
  for (var index = total - 1; index >= 1; index--) {
    final col = index % columns;
    final row = index ~/ columns;
    final center = Offset(
      originX + col * (cellWidth + gap) + cellWidth / 2,
      originY + row * (cellHeight + gap) + cellHeight / 2,
    );
    final turns =
        (index.isEven ? 1.0 : -1.0) * 0.006 + _signed(seed, index, 251) * 0.002;
    prints.add(
      AlbumCardPrint(
        photoIndex: index,
        center: center,
        width: stampWidth,
        height: stampHeight,
        turns: turns,
        pressedCenter: center,
        pressedWidth: stampWidth * 1.02,
        pressedHeight: stampHeight * 1.02,
        // 掀起：向同一侧多转一点
        pressedTurns: turns * 2.5 + (index.isEven ? 0.012 : -0.012),
        stamp: true,
      ),
    );
  }
  prints.add(
    AlbumCardPrint(
      photoIndex: 0,
      center: Offset(originX + cellWidth / 2, originY + cellHeight / 2),
      width: stampWidth,
      height: stampHeight,
      turns: -0.005,
      pressedCenter: Offset(originX + cellWidth / 2, originY + cellHeight / 2),
      pressedWidth: stampWidth * 1.03,
      pressedHeight: stampHeight * 1.03,
      pressedTurns: -0.03,
      isCover: true,
      stamp: true,
    ),
  );
  return prints;
}

/// 文件夹：照片像文件一样一层压一层地叠放。
///
/// 每层一张照片，靠后的层整体偏上、左右交替错开一点：静止时能看到
/// 错落的顶边和左右角；按住时封面向下滑出，背后的照片向上抽出、层距
/// 拉开并摆正，像把一摞文件从两头拉开。层距按照片数量压缩，13 张时
/// 最上层也仍在卡片内。
List<AlbumCardPrint> _windowsFolder(int backCount, int seed) {
  // 比上一版更大的画幅：整摞照片占满卡片宽度的大半
  const width = 0.76;
  const height = 0.56;
  // 封面静止时的位置；按住时再向下滑出一段，露出背后更多的照片
  const coverCenterY = 0.52;
  const coverPressDrop = 0.08;
  // 静止层距收得更紧；按住时背后的照片向上抽出更多，13 张也不会出卡片
  final restStep = math.min(0.024, 0.10 / math.max(1, backCount));
  final pressedStep = math.min(0.12, 0.22 / math.max(1, backCount));

  AlbumCardPrint buildPrint(int index) {
    final isCover = index == 0;
    // 靠后的层左右交替错开露角，封面居中压在最上面
    final restX = isCover ? 0.5 : 0.5 + (index.isEven ? 0.025 : -0.025);
    final restY = coverCenterY - restStep * index;
    final pressedX = isCover ? restX : 0.5 + (index.isEven ? 0.010 : -0.010);
    // 主图按住时向下滑出，背后的照片向上抽出
    final pressedY =
        isCover ? restY + coverPressDrop : coverCenterY - pressedStep * index;
    return AlbumCardPrint(
      photoIndex: index,
      center: Offset(restX, restY),
      width: width,
      height: height,
      turns: isCover ? 0 : (index.isEven ? 0.005 : -0.005),
      pressedCenter: Offset(pressedX, pressedY),
      pressedWidth: width,
      pressedHeight: height,
      pressedTurns: 0,
      isCover: isCover,
    );
  }

  // 最深处先画，越靠近封面越后画，封面最后压住整摞。
  return <AlbumCardPrint>[
    for (var index = backCount; index >= 1; index--) buildPrint(index),
    buildPrint(0),
  ];
}
