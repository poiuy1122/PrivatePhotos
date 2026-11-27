// 液体玻璃的真折射：BackdropFilter + ImageFilter.shader（Impeller-only）。
//
// 位置：lib/theme/glass/，被 lib/widgets/glass_surface.dart 的玻璃面板与
// 底部导航复用。
//
// 为什么现在能做了：Flutter 3.47 的 ImageFilter.shader 会把背景纹理作为
// sampler 交给片元着色器，着色器可以逐像素改变采样位置。这比 v55 的
// 「渐变描边 + 流动高光」更接近真实玻璃：边缘会把背景向内侧压缩，RGB
// 三通道错开一点形成色散。
//
// 平台取舍：ImageFilter.shader 只有 Impeller 支持。Web / Skia / 测试环境
// 上直接走普通 ImageFilter.blur，玻璃面板仍然能用，只是没有折射。
//
// 坐标方向：Flutter 3.47 交给 ImageFilter 着色器的背景纹理已经是屏幕
// 方向（左上为原点），着色器里**不能**再按旧文档给 GLES 翻转 y；加了会
// 采到上下颠倒的背景。详见 shaders/glass_refract.frag 的注释。
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// 全局只加载一次的折射着色器程序。
///
/// 每个玻璃面板需要自己的 [ui.FragmentShader] 来存 uniform（边缘宽度、
/// 强度不同），但 [ui.FragmentProgram] 是编译产物，可以共用。
class GlassRefractionProgram {
  const GlassRefractionProgram._();

  static Future<ui.FragmentProgram?>? _future;
  static ui.FragmentProgram? _program;

  /// 当前渲染后端是否支持 [ui.ImageFilter.shader]（仅 Impeller）。
  ///
  /// 设置页用它区分「主题没生效」和「设备不支持折射」：后端不支持时
  /// 玻璃仍然有模糊 / 染色 / 流光，只是没有边缘透镜。
  static bool get isSupported => ui.ImageFilter.isShaderFilterSupported;

  /// 加载着色器；重复调用只编译一次，失败也只记一次日志。
  static Future<ui.FragmentProgram?> load() {
    final loaded = _program;
    if (loaded != null) return Future<ui.FragmentProgram?>.value(loaded);
    return _future ??= _load();
  }

  static Future<ui.FragmentProgram?> _load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/glass_refract.frag',
      );
      _program = program;
      return program;
    } catch (error, stack) {
      // 老设备 / 非 Impeller 后端：保持模糊玻璃，不让整个主题挂掉。
      debugPrint('玻璃折射着色器加载失败，退回普通模糊: $error\n$stack');
      return null;
    }
  }
}

/// 带折射的 BackdropFilter。
///
/// 不负责圆角裁切：调用方在外面包 ClipRRect。着色器按传入的
/// [cornerRadius] 用圆角矩形 SDF 计算边缘法线，圆角处的位移方向与真实
/// 裁切边缘一致；不传圆角则按直角处理。开启 [mirror] 时，着色器还会把
/// 面板顶边以上的背景镜像映回面板内部（底部导航用）。
class GlassBackdropFilter extends StatefulWidget {
  const GlassBackdropFilter({
    super.key,
    required this.child,
    required this.blurSigma,
    required this.panelWidth,
    this.refract = true,
    this.mirror = false,
    this.mirrorStrength = 0.18,
    this.mirrorFade = 0.85,
    this.edgeLogical = 60,
    this.strengthLogical = 20,
    this.chroma = 0.45,
    this.zoom = 0.008,
    this.cornerRadius = 0,
  });

  /// 被模糊 / 折射的内容（玻璃的染色层与前景）
  final Widget child;

  /// 模糊半径（逻辑像素）
  final double blurSigma;

  /// 面板的逻辑宽度，用来把「边缘宽度 / 位移」换算成与分辨率无关的比例
  final double panelWidth;

  /// 是否尝试启用折射；false 或平台不支持时只做模糊
  final bool refract;

  /// 是否在面板内映出「面板上方的内容」。
  ///
  /// 着色器把面板上方的背景按面板顶边做垂直镜像、随深度淡出，像一块
  /// 平放的玻璃把上方的画映进自身。只有底部导航这种悬浮在照片上的窄条
  /// 需要；其它面板上方多是页面内容，开了会让卡片映出不相关的影像。
  final bool mirror;

  /// 反射与面板底色混合的比例 0~1。
  final double mirrorStrength;

  /// 反射在面板高度的多少比例处淡出（0~1）。
  final double mirrorFade;

  /// 边缘透镜带宽度（逻辑像素）
  final double edgeLogical;

  /// 最大采样位移（逻辑像素）
  final double strengthLogical;

  /// RGB 色散比例；0 表示不色散
  final double chroma;

  /// 中心轻微放大比例
  final double zoom;

  /// 面板外圆角（逻辑像素）。
  ///
  /// 着色器用圆角矩形 SDF 计算边缘法线：不传的话，圆角处只能按最近的一条
  /// 直边方向偏移，角落会被「斜着扯」而不是被透镜压弯。0 表示直角。
  final double cornerRadius;

  @override
  State<GlassBackdropFilter> createState() => _GlassBackdropFilterState();
}

class _GlassBackdropFilterState extends State<GlassBackdropFilter> {
  /// 本面板的着色器实例；null 表示还在加载或平台不支持，先走纯模糊。
  ui.FragmentShader? _shader;

  /// 防止重复发起加载（多个面板共用同一个 Future）。
  bool _loadStarted = false;

  /// 用来读面板在屏幕上的全局矩形。
  ///
  /// BackdropFilter 的 shader 坐标是**全屏坐标**，不是面板局部坐标；
  /// 不把面板矩形传给 shader，边缘检测会落在屏幕四边而不是玻璃四边。
  final GlobalKey _panelKey = GlobalKey(debugLabel: 'glass-panel');

  /// 上一次测量时的屏幕尺寸，用来在旋转 / 分屏时重新测量。
  Size? _screenSize;

  /// 面板全局矩形（逻辑像素）
  Rect? _panelRect;

  /// 防止同一个 post-frame 里重复排队测量。
  bool _measureScheduled = false;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final screen = MediaQuery.sizeOf(context);
    if (_screenSize != screen) {
      _screenSize = screen;
      _panelRect = null;
      _scheduleMeasure();
    }
  }

  @override
  void didUpdateWidget(covariant GlassBackdropFilter oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 主题切换时 refract 可能从 false 变 true（例如运行中打开玻璃主题）。
    if (!oldWidget.refract && widget.refract) _loadShader();
    // 父级重建可能改变面板位置 / 尺寸（窗口缩放、安全区变化）。
    // 测量本身很便宜，且矩形没变时不会 setState，不会引发重建循环。
    if (widget.refract && _shader != null) _scheduleMeasure();
  }

  Future<void> _loadShader() async {
    if (_loadStarted || !widget.refract) return;
    // 非 Impeller 后端直接不加载：ImageFilter.shader 会抛 UnsupportedError。
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    _loadStarted = true;
    final program = await GlassRefractionProgram.load();
    if (!mounted || program == null) return;
    setState(() => _shader = program.fragmentShader());
    _scheduleMeasure();
  }

  /// 布局结束后读一次面板的全局矩形。
  ///
  /// 只在矩形变化时 setState。固定组件（导航、设置卡片）平时只测一次；
  /// 父级重建（选择态、窗口缩放）后会再补测。滚动列表里的卡片不应开启
  /// 折射：矩形每帧都在变，不值得每帧重建一次滤镜。
  void _scheduleMeasure() {
    if (!widget.refract || _measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted || !widget.refract) return;
      final box = _panelKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      final old = _panelRect;
      if (old != null &&
          (rect.left - old.left).abs() <= 0.5 &&
          (rect.top - old.top).abs() <= 0.5 &&
          (rect.width - old.width).abs() <= 0.5 &&
          (rect.height - old.height).abs() <= 0.5) {
        return;
      }
      setState(() => _panelRect = rect);
    });
  }

  @override
  void dispose() {
    // 先释放原生着色器，再交给框架回收 State。
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 每次重建都补一次测量：面板可能因为选择态 / 窗口缩放换了位置。
    // 矩形没变时 post-frame 回调直接返回，不会 setState。
    if (widget.refract) _scheduleMeasure();
    final blur = ui.ImageFilter.blur(
      sigmaX: widget.blurSigma,
      sigmaY: widget.blurSigma,
      tileMode: ui.TileMode.clamp,
    );
    final shader = _shader;
    final rect = _panelRect;
    if (shader == null || rect == null || rect.width <= 0 || rect.height <= 0) {
      // 着色器或有效面板矩形还没准备好：先用纯模糊，下一帧再试。
      return BackdropFilter(key: _panelKey, filter: blur, child: widget.child);
    }

    // BackdropFilter 的输入是整块屏幕；把面板矩形换算成屏幕归一化坐标。
    final screen = MediaQuery.sizeOf(context);
    final screenWidth = screen.width <= 0 ? 1.0 : screen.width;
    final screenHeight = screen.height <= 0 ? 1.0 : screen.height;
    // 正常路径直接用测出来的宽度；panelWidth 只在某些嵌入场景量不到时兜底。
    final panelWidth = rect.width > 0
        ? rect.width
        : (widget.panelWidth > 0 ? widget.panelWidth : 1.0);

    // uniform 槽位：uSize 是 vec2（0、1）；之后依次是
    // uPanelOrigin(2、3)、uPanelSize(4、5)、四个 float(6~9)、
    // 圆角半径 uRadiusRatio(10)、反射强度 uMirror(11)、淡出 uMirrorFade(12)。
    shader.setFloat(2, rect.left / screenWidth);
    shader.setFloat(3, rect.top / screenHeight);
    shader.setFloat(4, rect.width / screenWidth);
    shader.setFloat(5, rect.height / screenHeight);
    shader.setFloat(6, widget.edgeLogical / panelWidth);
    shader.setFloat(7, widget.strengthLogical / panelWidth);
    shader.setFloat(8, widget.chroma);
    shader.setFloat(9, widget.zoom);
    shader.setFloat(10, panelWidth > 0 ? widget.cornerRadius / panelWidth : 0);
    // uniform 11/12：上方反射强度与淡出距离。0 表示关闭，仍然走同一份
    // 着色器程序，切换主题时不用重新编译。
    shader.setFloat(
      11,
      widget.mirror ? widget.mirrorStrength.clamp(0.0, 1.0) : 0.0,
    );
    shader.setFloat(12, widget.mirrorFade.clamp(0.01, 1.0));

    // 先折射、再模糊：物理上等价于光线穿过有弧度的玻璃后再被磨砂打散。
    final filter = ui.ImageFilter.compose(
      outer: blur,
      inner: ui.ImageFilter.shader(shader),
    );
    return BackdropFilter(key: _panelKey, filter: filter, child: widget.child);
  }
}
