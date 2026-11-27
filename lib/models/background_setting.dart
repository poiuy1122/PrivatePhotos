// 页面背景图配置
// 位置用 Alignment 的 -1~1 表示：0 居中，±1 分别贴到对应边缘。
// 之所以只存两张标量、不存像素偏移：不同设备、横竖屏切换后屏幕尺寸都会变，
// 归一化位置才能让同一张图在每种屏幕上保持一致的构图。
//
// 与其它模型一样是纯数据类，不依赖 Flutter；UI 层再用 alignment 换算成
// Alignment 交给 Image 渲染。

/// 一张背景图片：媒体 id + 归一化显示位置。
///
/// [fileName] 是仓库为这份背景单独保存的副本（相对根目录的路径）。设置
/// 背景时会复制一份图片到 `backgrounds/`
class BackgroundSetting {
  const BackgroundSetting({
    required this.itemId,
    this.alignmentX = 0,
    this.alignmentY = 0,
    this.scale = 1,
    this.fileName,
  });

  /// 背景图允许的最小 / 最大放大倍数。
  ///
  /// 下限 1 表示至少铺满页面（cover）；缩到 1 以下会露出底色
  static const double minScale = 1;

  /// 上限 3
  static const double maxScale = 3;

  /// 引用媒体库里的条目 id；背景副本缺失时回退到这张图。
  final String itemId;

  /// 背景副本的相对路径（如 `backgrounds/12_photo.jpg`）；null 表示旧配置，
  /// 还没有独立副本。
  final String? fileName;

  /// 横向位置 -1（显示最左）~ 1（显示最右）；0 为居中。
  final double alignmentX;

  /// 纵向位置 -1（显示最上）~ 1（显示最下）；0 为居中。
  final double alignmentY;

  /// 放大倍数 1~3；1 为 cover 铺满，3 为最大的局部放大。
  ///
  /// 与位置一起保存：同一张图放大后仍能按原来的构图裁切，换设备或
  /// 横竖屏切换后画面不会跳。
  final double scale;

  /// 复制一份配置并替换部分字段；[fileName] 传 null 时保留原副本。
  BackgroundSetting copyWith({
    String? fileName,
    double? alignmentX,
    double? alignmentY,
    double? scale,
  }) {
    return BackgroundSetting(
      itemId: itemId,
      fileName: fileName ?? this.fileName,
      alignmentX: alignmentX ?? this.alignmentX,
      alignmentY: alignmentY ?? this.alignmentY,
      scale: scale ?? this.scale,
    );
  }

  /// 两份配置是否等价；用于 setter 跳过无意义的通知与写盘。
  bool sameAs(BackgroundSetting? other) {
    if (other == null) return false;
    return other.itemId == itemId &&
        (other.fileName ?? '') == (fileName ?? '') &&
        (other.alignmentX - alignmentX).abs() < 0.001 &&
        (other.alignmentY - alignmentY).abs() < 0.001 &&
        (other.scale - scale).abs() < 0.001;
  }

  /// 序列化；键名尽量短，索引里会按相册保存多份。
  ///
  /// 放大倍数为 1 时省略 `s`：旧配置本来就没有这个键，读取端按 1 处理，
  /// 索引也能少存一份冗余。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'itemId': itemId,
    if (fileName != null) 'file': fileName,
    'x': alignmentX,
    'y': alignmentY,
    if ((scale - 1).abs() > 0.001) 's': scale,
  };

  /// 从索引恢复；格式不对（缺 id、类型错误）时返回 null，调用方按未设置处理。
  ///
  /// 位置越界（手改索引、旧数据）在这里 clamp 回 -1~1，放大倍数 clamp 回
  /// 1~3，渲染层不再重复防御。
  static BackgroundSetting? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final itemId = raw['itemId'];
    if (itemId is! String || itemId.isEmpty) return null;
    final rawFile = raw['file'];
    final fileName = rawFile is String && rawFile.isNotEmpty ? rawFile : null;
    double read(String key) {
      final value = raw[key];
      if (value is! num) return 0;
      return value.toDouble().clamp(-1.0, 1.0);
    }

    final rawScale = raw['s'];
    final scale = rawScale is num
        ? rawScale.toDouble().clamp(minScale, maxScale)
        : 1.0;
    return BackgroundSetting(
      itemId: itemId,
      fileName: fileName,
      alignmentX: read('x'),
      alignmentY: read('y'),
      scale: scale,
    );
  }
}
