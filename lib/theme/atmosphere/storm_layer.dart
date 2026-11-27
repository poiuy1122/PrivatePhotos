// 全屏雷雨氛围层：静态天幕、闪电、雨幕、全屏闪光，氛围层里最重的一层。
//
// 位置：lib/theme/atmosphere/，由 AtmosphereOverlay 放在 Stack 最上面，
// 也是唯一用到 shaders/*.frag 的氛围层。
// 为什么用着色器：四层视差雨幕与整屏湿雾逐像素算会掉帧，交给
// GPU 每帧只更新几个 uniform；仍保留纯 Dart 雨幕降级以防后端不支持。
// 用 Ticker 而非 AnimationController：落雷计时与雨滴位移要真实帧间 dt。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import 'storm_signal.dart';
import 'lightning_bolt.dart';

/// 全屏雷雨氛围层。
///
/// 画面由四层叠出来（从下往上）：
/// 1. `storm_sky.frag`：静态薄纱、空气雾与暗角（原来会漂移的乌云层已删除）
/// 2. 分叉闪电：CPU 生成的「中点位移」枝杈，加三层辉光；一次落雷有两道微差闪烁
/// 3. `storm_rain.frag`：四层视差雨幕，风越大越斜，闪电时雨滴被点亮
/// 4. 全屏闪光：短促的多段脉冲，像真实雷击把界面整体照亮一下
///
/// 层本身用 [IgnorePointer] 包住，不拦截任何翻页 / 缩放 / 长按手势。
///
/// 刷新来源有三处，全部只推进 [_repaint]（painter 的 repaint 通道），
/// 从不 setState：Ticker 每帧、手动召唤闪电的信号、着色器异步加载完成。
class StormLayer extends StatefulWidget {
  const StormLayer({
    super.key,
    this.density = 1.0,
    this.wind = 1.0,
    this.strikeRate = 1.0,
    this.dark = true,
    this.paused = false,
  });

  /// 雨量 0.2~0.5
  ///
  /// 传给着色器的 uDensity：只改雨丝覆盖密度与云层厚度，不改下落速度。
  final double density;

  /// 风力 0~2（雨的角度与下落速度）
  ///
  /// 只影响 uWind，不参与落雷频率计算：风大不代表雷多。
  final double wind;

  /// 自动落雷频率 0~2；0 表示不自动打雷（仍可在设置里手动召唤）
  ///
  /// 实际间隔 = 7 秒 ÷ 频率，再乘 0.55~1.70 的随机抖动，见 [_scheduleNext]。
  final double strikeRate;

  /// 深色主题（夜晚雷雨）用亮雨与 plus 辉光
  final bool dark;

  /// 开发者测试的全局暂停：停止 Ticker，雨幕与闪电停在当前帧；
  /// 恢复时重新起跑 Ticker，但保留已累计的时间轴，不会重置雨幕。
  final bool paused;

  @override
  State<StormLayer> createState() => _StormLayerState();
}

class _StormLayerState extends State<StormLayer>
    with SingleTickerProviderStateMixin {
  /// 用 createTicker 而不是 AnimationController：雷雨要的是「这一帧距上一帧
  /// 过了多少秒」，用来推进雨滴位移和落雷倒计时，而不是 0~1 的进度。
  late final Ticker _ticker = createTicker(_onTick);

  /// 复用的帧快照：每帧就地更新，避免 60fps 下不断分配新对象。
  final _StormFrame _frame = _StormFrame();

  /// 当前存活的闪电；上限 4 条、单条寿命 2.6s，见 [_spawnStrike]。
  final List<_Strike> _strikes = <_Strike>[];

  /// 不设种子：每次进入雷雨的时刻、落点、枝杈都是新的。
  final math.Random _random = math.Random();

  /// 手工重绘信号：painter 以它作 repaint 源，value++ 等于「下一帧重画」，
  /// 完全绕开 setState 与 build。
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);

  /// 降级雨幕的雨滴表：进页面时生成一次，之后只按时间推进，不再重建。
  late final List<_FallbackDrop> _fallbackDrops = _buildFallbackDrops();

  /// 着色器与 uniform 写入器；加载失败时保持 null，painter 走 Dart 降级分支。
  ui.FragmentShader? _skyShader;
  ui.FragmentShader? _rainShader;
  _SkyUniforms? _skyUniforms;
  _RainUniforms? _rainUniforms;

  /// 从打开页面起单调累计的秒数，喂给着色器的 uTime、也当落雷的时间轴。
  ///
  /// 只增不减：一旦归零，云纹和雨滴会瞬间跳回起点，看起来像卡了一下。
  double _time = 0;

  /// 上一帧的 elapsed 秒数，用来求帧间 dt；0 表示还没收到第一帧。
  double _lastElapsedSeconds = 0;

  /// 距离下次自动落雷还有多少秒；infinity 表示不自动打雷。
  double _secondsUntilStrike = 0;

  /// 固定的随机种子，只给着色器用：同一场雷雨的云纹在会话内保持一致。
  late final double _seed = _random.nextDouble() * 80;

  @override
  void initState() {
    super.initState();
    // 起始相位随机 0~75 秒：避免每次打开都从同一朵云、同一段雨开始。
    _time = _random.nextDouble() * 75;
    _frame.time = _time;
    // 首次落雷给更短的等待（见 _scheduleNext 的 initial），让效果尽快出现。
    _scheduleNext(initial: true);
    // 设置页「召唤闪电」通过这个全局信号打进来，详见 storm_signal.dart。
    kLightningSignal.addListener(_onLightningSignal);
    // 异步加载，不阻塞首帧；加载失败会自动降级，见 _loadShaders。
    _loadShaders();
    if (!widget.paused) _startTicker();
  }

  @override
  void didUpdateWidget(covariant StormLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 频率变了就重排一次倒计时，避免沿用旧 rate 算出的长间隔。
    if (oldWidget.strikeRate != widget.strikeRate) {
      _scheduleNext(initial: true);
    }
    if (oldWidget.paused != widget.paused) {
      if (widget.paused) {
        _ticker.stop();
      } else {
        _startTicker();
      }
    }
    // 其余参数（雨量 / 风 / 深浅色）由 painter 直接读 widget，无需重建状态；
    // 这里只补一次重绘，让静态帧也能马上反映新参数。
    _repaint.value++;
  }

  @override
  void dispose() {
    // 顺序不能反：先摘掉全局信号，避免 dispose 后回调仍进来改已释放的状态；
    // 再释放 Ticker / 重绘通道 / 两个原生着色器对象（不 dispose 会漏显存）。
    kLightningSignal.removeListener(_onLightningSignal);
    _ticker.dispose();
    _repaint.dispose();
    _skyShader?.dispose();
    _rainShader?.dispose();
    super.dispose();
  }

  Future<void> _loadShaders() async {
    try {
      final skyProgram = await ui.FragmentProgram.fromAsset(
        'shaders/storm_sky.frag',
      );
      final rainProgram = await ui.FragmentProgram.fromAsset(
        'shaders/storm_rain.frag',
      );
      final skyShader = skyProgram.fragmentShader();
      final rainShader = rainProgram.fragmentShader();
      final skyUniforms = _SkyUniforms(skyShader);
      final rainUniforms = _RainUniforms(rainShader);
      // await 期间页面可能已被销毁（用户秒退）：此时必须自己把刚创建的
      // 原生着色器释放掉，否则既没有人用、也没有人 dispose。
      if (!mounted) {
        skyShader.dispose();
        rainShader.dispose();
        return;
      }
      // 只有「着色器可用」这一件事需要重建 widget 树，所以这里可以 setState；
      // 之后每帧的动画全部走 _repaint 通道。
      setState(() {
        _skyShader = skyShader;
        _rainShader = rainShader;
        _skyUniforms = skyUniforms;
        _rainUniforms = rainUniforms;
      });
      _repaint.value++;
    } catch (error, stack) {
      // 某些自绘后端极老/被裁剪时着色器可能不可用：退回 Dart 画的雨幕，
      // 保留闪电与氛围，不让整个效果直接消失。
      debugPrint('雷雨着色器加载失败，使用降级雨幕: $error\n$stack');
    }
  }

  void _startTicker() {
    // 已经在跑就别重复 start。
    if (_ticker.isActive) return;
    // 归零后第一帧会被当作基准帧丢掉（见 _onTick），不会算出一个巨大 dt。
    _lastElapsedSeconds = 0;
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    final seconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    // 第一帧没有「上一帧」可比，先记下时间直接返回，避免 dt 取到巨大值。
    if (_lastElapsedSeconds == 0) {
      _lastElapsedSeconds = seconds;
      return;
    }
    var dt = seconds - _lastElapsedSeconds;
    _lastElapsedSeconds = seconds;
    if (dt <= 0) return;
    // 应用切到后台再回来时，Ticker 的 elapsed 会跳一大段：夹一下，
    // 避免一次补算出一串闪电。
    if (dt > 0.22) dt = 0.22;

    _time += dt;
    // 0.02 是「不自动打雷」的判断阈值：设置里把频率拖到 0 时，
    // 浮点残值仍可能大于 0，所以不能直接和 0 比。
    if (widget.strikeRate > 0.02) {
      _secondsUntilStrike -= dt;
      if (_secondsUntilStrike <= 0) {
        _spawnStrike(manual: false);
        _scheduleNext();
      }
    }
    _updateFrame();
    // 唯一的重绘触发点：value 自增，painter 的 repaint 通道随即重画。
    _repaint.value++;
  }

  void _scheduleNext({bool initial = false}) {
    final rate = widget.strikeRate.clamp(0.0, 2.0);
    // 频率接近 0 时用 infinity 表示「永不打雷」，_onTick 里也就不用再判空。
    if (rate <= 0.02) {
      _secondsUntilStrike = double.infinity;
      return;
    }
    // 基准间隔 7 秒 ÷ 频率：频率 1 约 7 秒一次，频率 2 约 3.5 秒一次。
    final base = 7.0 / rate;
    // 0.55~1.70 的随机抖动：雷击不能像节拍器，疏密不均才像自然现象。
    final jitter = 0.55 + _random.nextDouble() * 1.15;
    var next = base * jitter;
    // 首雷 2.6~5.6 秒：太晚用户会以为效果坏了，太早又来不及看清雨幕。
    if (initial) next = 2.6 + _random.nextDouble() * 3.0;
    // 下限 1.1s 防止高频下闪电叠成一团糊光；上限 45s 防止低频时久等。
    _secondsUntilStrike = next.clamp(1.1, 45.0);
  }

  void _onLightningSignal() {
    // 暂停时没有 Ticker 推进寿命，生成了也只会僵在起始帧；
    // 直接忽略手动召唤，恢复后按钮仍然可用。
    if (widget.paused) return;
    _spawnStrike(manual: true);
    _updateFrame();
    _repaint.value++;
  }

  void _spawnStrike({required bool manual}) {
    // 手动召唤必为落地雷：用户按按钮时期待的是「一道劈下来的闪电」，
    // 随机成云闪（sheet）或远处微光（distant）会像没反应。
    final roll = _random.nextDouble();
    final kind = manual
        ? _StrikeKind.ground
        // 0.58 落地 / 0.26 云闪 / 0.16 远处：多数是落地雷，画面才有主次。
        : roll < 0.58
        ? _StrikeKind.ground
        : roll < 0.84
        ? _StrikeKind.sheet
        : _StrikeKind.distant;

    LightningBolt? boltA;
    LightningBolt? boltB;
    // 闪光中心默认落在画面中部偏上；落地雷随后会被改成闪电的实际根点。
    var originX = 0.16 + _random.nextDouble() * 0.68;
    var originY = 0.10 + _random.nextDouble() * 0.18;
    double intensity;

    if (kind == _StrikeKind.ground) {
      boltA = LightningBolt.generate(_random);
      originX = boltA.start.dx;
      // 云底照亮位置比闪电根点再低 0.12 屏高：真实的云是被下方通道照亮的。
      originY = (boltA.start.dy + 0.12).clamp(0.08, 0.30);
      // 大多数落地雷带一道「复击」：同一位置、不同抖动，闪两次更像真的。
      if (manual || _random.nextDouble() < 0.85) {
        boltB = LightningBolt.generate(
          _random,
          startX: boltA.start.dx,
          endY: boltA.end.dy,
        );
      }
      // 手动召唤更亮（1.28~1.44），自动的克制在 0.78~1.22，避免频繁刺眼。
      intensity = manual
          ? 1.28 + _random.nextDouble() * 0.16
          : 0.78 + _random.nextDouble() * 0.44;
    } else if (kind == _StrikeKind.sheet) {
      // 云闪：没有实体闪电几何，只有云层内部的一次大范围泛光。
      intensity = 0.48 + _random.nextDouble() * 0.34;
      originY = 0.07 + _random.nextDouble() * 0.16;
    } else {
      // 远处雷：最暗，只让天边隐约亮一下，用来拉出纵深。
      intensity = 0.30 + _random.nextDouble() * 0.24;
      originY = 0.08 + _random.nextDouble() * 0.20;
    }

    _strikes.add(
      _Strike(
        kind: kind,
        startTime: _time,
        // 夹在 4%~96% 横、5%~40% 纵：保证光源始终在天空区域内，
        // 不会跑到画面外或被内容区挡住。
        origin: Offset(originX.clamp(0.04, 0.96), originY.clamp(0.05, 0.40)),
        intensity: intensity,
        boltA: boltA,
        boltB: boltB,
      ),
    );
    // 最多同时留 4 条：再多也只是互相叠加成一片白，还白白增加了绘制量。
    if (_strikes.length > 4) _strikes.removeAt(0);
  }

  void _updateFrame() {
    // 2.6s 是单条闪电的最长寿命（含余辉），超过就可以回收了。
    _strikes.removeWhere((strike) => _time - strike.startTime > 2.6);
    _frame.time = _time;
    var flash = 0.0;
    var weightSum = 0.0;
    var weightedX = 0.0;
    var weightedY = 0.0;
    for (final strike in _strikes) {
      final value = strike.flashAt(_time);
      if (value <= 0) continue;
      flash += value;
      // 落地雷权重 1.0、其余 0.62：多处同时闪光时，画面应该被最亮的
      // 那道落地雷「拉」过去，而不是被一堆弱云闪平均到正中。
      final weight = value * (strike.kind == _StrikeKind.ground ? 1.0 : 0.62);
      weightedX += strike.origin.dx * weight;
      weightedY += strike.origin.dy * weight;
      weightSum += weight;
    }
    // 上限 1.8：多次落雷叠加后仍要留出「再亮一点」的余量，不然会过曝。
    _frame.flash = flash.clamp(0.0, 1.8);
    if (weightSum > 0.0001) {
      _frame.flashPosition = Offset(
        weightedX / weightSum,
        weightedY / weightSum,
      );
    }
  }

  List<_FallbackDrop> _buildFallbackDrops() {
    // 固定种子：降级雨幕的分布每次启动都一样，便于复现问题。
    final random = math.Random(20261102);
    // 190 滴是折中：再少雨幕就显稀，再多纯 Dart 逐滴绘制会开始吃 CPU。
    return List<_FallbackDrop>.generate(190, (_) {
      return _FallbackDrop(
        x: random.nextDouble(),
        y: random.nextDouble(),
        speed: 0.55 + random.nextDouble() * 1.7,
        length: 14 + random.nextDouble() * 46,
        width: 0.55 + random.nextDouble() * 1.9,
        alpha: 0.10 + random.nextDouble() * 0.30,
      );
    }, growable: false);
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      // 雷雨层铺满整屏但不吃手势，下面的相册照常滑动。
      child: RepaintBoundary(
        // 独立图层：每帧重绘的只是这张画布，不会连带相册内容重绘。
        child: CustomPaint(
          size: Size.infinite,
          // isComplex/willChange 是给 Skia 的提示：这块画面每帧都变、
          // 且构图复杂，值得单独缓存/走更快的绘制路径。
          isComplex: true,
          willChange: true,
          painter: _StormPainter(
            frame: _frame,
            strikes: _strikes,
            fallbackDrops: _fallbackDrops,
            density: widget.density,
            wind: widget.wind,
            dark: widget.dark,
            seed: _seed,
            // repaint 传 ValueNotifier：状态层 value++ 即可请求重绘，
            // 无需 setState，也就不触发 build。
            repaint: _repaint,
            skyShader: _skyShader,
            rainShader: _rainShader,
            skyUniforms: _skyUniforms,
            rainUniforms: _rainUniforms,
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------------
// 数据
// --------------------------------------------------------------------------

/// 一帧内「所有闪电合成后的结果」。
///
/// 用可变对象而不是新建不可变快照：60fps 下每帧都 new 一份会产生大量短命
/// 对象，GC 抖动反而比多几个字段更贵。
class _StormFrame {
  /// 着色器/降级天空用的时间（秒），单调递增。
  double time = 0;

  /// 合成后的全屏闪光强度，0~1.8，1.0 以上属于「过曝」档。
  double flash = 0;

  /// 闪光中心（0~1 归一化），喂给天空着色器照亮云底。
  Offset flashPosition = const Offset(0.5, 0.2);
}

/// 闪电的三种形态，决定亮度、几何与闪光包络。
enum _StrikeKind {
  /// 落地雷：有实体枝杈，最亮，权重最高。
  ground,

  /// 云闪：只有云层内部泛光，没有可见的闪电。
  sheet,

  /// 远处雷：只在天边留下一点微光，用来拉景深。
  distant,
}

/// 一次落雷的完整状态：形态、发生时刻、光源位置、亮度倍率和闪电几何。
///
/// 字段全部 final：落雷一旦生成就不再变化，后面所有「闪几下、什么时候灭」
/// 都由 [flashAt] / [boltOpacityAt] 按时间算出来，不需要逐帧改状态。
class _Strike {
  const _Strike({
    required this.kind,
    required this.startTime,
    required this.origin,
    required this.intensity,
    this.boltA,
    this.boltB,
  });

  final _StrikeKind kind;

  /// 生成时刻（_time 秒），所有包络都以它为 0 点。
  final double startTime;

  /// 闪光中心与云底照亮位置（0~1 归一化屏幕坐标）。
  final Offset origin;

  /// 亮度倍率：手动召唤 > 自动落地 > 云闪 > 远处。
  final double intensity;

  /// 主闪电；云闪/远处雷为 null。
  final LightningBolt? boltA;

  /// 复击的第二道闪电（仅落地雷、且按概率生成）。
  final LightningBolt? boltB;

  /// 闪电对环境的照明包络：前两次主脉冲 + 一段很长的余辉。
  double flashAt(double now) {
    final t = now - startTime;
    // 2.4s 后恒为 0：比 _updateFrame 的 2.6s 回收点略早，先熄灭再移除。
    if (t < 0 || t > 2.4) return 0;
    // 三段高斯：0.018s 的初闪、0.135s 的二次回击、0.305s 的余波。
    // 间隔故意不均匀——等距脉冲会听/看成频闪灯，而不是雷。
    final first = _pulse(t, 0.018, 0.034);
    final second = _pulse(t, 0.135, 0.055);
    final third = _pulse(t, 0.305, 0.100);
    // 指数余辉：真实雷击过后，云层还会亮上几百毫秒才暗下去。
    final afterglow = 0.065 * math.exp(-t * 1.45);
    // 云闪/远处雷没有实体闪电，多补一段 0.52s 的宽脉冲当大范围泛光。
    final broad = kind == _StrikeKind.ground ? 0 : 0.22 * _pulse(t, 0.52, 0.20);
    // 0.68 / 0.38 逐级衰减：后两个峰只是前一个的回声，不能一样亮。
    final shape = first + 0.68 * second + 0.38 * third + broad + afterglow;
    // 形态系数：同一套包络，落地雷全亮，云闪七成，远处只剩一半。
    final kindScale = switch (kind) {
      _StrikeKind.ground => 1.0,
      _StrikeKind.sheet => 0.72,
      _StrikeKind.distant => 0.52,
    };
    return shape * intensity * kindScale;
  }

  /// 两条微差闪电分别出现的亮度（复击的感觉）。
  ///
  /// [variant] 0 = 主闪，1 = 复击；两者峰值时间错开约 0.1s，
  /// 于是看起来是同一位置被劈了两次，而不是两条并排的闪电。
  double boltOpacityAt(double now, int variant) {
    if (kind != _StrikeKind.ground) return 0;
    final t = now - startTime;
    // 1.25s 后本体归零，比环境包络（2.4s）短：闪电先消失，余光再散。
    if (t < 0 || t > 1.25) return 0;
    // A：0.02 / 0.25 / 0.56s 三峰；B：0.135 / 0.39s 两峰，A 更亮更早。
    final value = variant == 0
        ? _pulse(t, 0.020, 0.042) +
              0.56 * _pulse(t, 0.250, 0.055) +
              0.18 * _pulse(t, 0.560, 0.090)
        : 0.82 * _pulse(t, 0.135, 0.045) + 0.42 * _pulse(t, 0.390, 0.070);
    return value.clamp(0.0, 1.0);
  }

  /// 归一化高斯脉冲：[center] 秒处取 1，[width] 是时间宽度（越大越软）。
  static double _pulse(double t, double center, double width) {
    final x = (t - center) / width;
    return math.exp(-x * x);
  }
}

/// 纯 Dart 降级雨幕的单滴数据：坐标归一化，绘制时才乘画布尺寸。
///
/// 所有字段在启动时一次定死，运行期只按速度推进 y，不重建对象数组。
class _FallbackDrop {
  const _FallbackDrop({
    required this.x,
    required this.y,
    required this.speed,
    required this.length,
    required this.width,
    required this.alpha,
  });

  final double x;
  final double y;

  /// 每秒下落的归一化屏高比例（0.55~2.25），决定前后层次。
  final double speed;

  /// 雨丝长度（逻辑像素 14~60），近处的雨滴拖得更长。
  final double length;
  final double width;

  /// 0.10~0.40：远处的雨几乎透明，才有纵深。
  final double alpha;
}

// --------------------------------------------------------------------------
// Uniform 绑定：按名字取槽位，不依赖 uniform 声明顺序。
// --------------------------------------------------------------------------

/// `storm_sky.frag` 的 uniform 槽位，构造时按名字解析一次。
///
/// 之所以缓存 slot 而不是每帧 `setFloat` 按序号写：GLSL 编译器会重排/
/// 剔除未使用的 uniform，按名字解析才不会因为改 shader 而错位。
class _SkyUniforms {
  _SkyUniforms(ui.FragmentShader shader)
    : size = shader.getUniformVec2('uSize'),
      density = shader.getUniformFloat('uDensity'),
      dark = shader.getUniformFloat('uDark');

  final ui.UniformVec2Slot size;
  final ui.UniformFloatSlot density;
  final ui.UniformFloatSlot dark;

  /// 天幕是静态的（没有 uTime），只在尺寸 / 雨量 / 明暗变化时写一次参数。
  void apply({
    required Size canvasSize,
    required double densityValue,
    required double darkValue,
  }) {
    size.set(canvasSize.width, canvasSize.height);
    density.set(densityValue);
    dark.set(darkValue);
  }
}

/// `storm_rain.frag` 的 uniform 槽位。
///
/// 比天空少一个 uFlashPos：雨滴不需要知道闪电在哪，只靠 uFlash 整体提亮，
/// 否则近处雨丝会跟着闪光中心一起「聚」过去，反而假。
class _RainUniforms {
  _RainUniforms(ui.FragmentShader shader)
    : size = shader.getUniformVec2('uSize'),
      time = shader.getUniformFloat('uTime'),
      flash = shader.getUniformFloat('uFlash'),
      density = shader.getUniformFloat('uDensity'),
      wind = shader.getUniformFloat('uWind'),
      dark = shader.getUniformFloat('uDark'),
      seed = shader.getUniformFloat('uSeed');

  final ui.UniformVec2Slot size;
  final ui.UniformFloatSlot time;
  final ui.UniformFloatSlot flash;
  final ui.UniformFloatSlot density;
  final ui.UniformFloatSlot wind;
  final ui.UniformFloatSlot dark;
  final ui.UniformFloatSlot seed;

  /// 与天空同理，7 个 uniform 全按名字写入；uFlash 只控制雨丝提亮。
  void apply({
    required Size canvasSize,
    required double timeValue,
    required double flashValue,
    required double densityValue,
    required double windValue,
    required double darkValue,
    required double seedValue,
  }) {
    size.set(canvasSize.width, canvasSize.height);
    time.set(timeValue);
    flash.set(flashValue);
    density.set(densityValue);
    wind.set(windValue);
    dark.set(darkValue);
    seed.set(seedValue);
  }
}

// --------------------------------------------------------------------------
// 绘制
// --------------------------------------------------------------------------

class _StormPainter extends CustomPainter {
  /// [repaint] 是 State 里的 ValueNotifier，`value++` 就会触发下一帧重绘；
  /// [frame] / [strikes] 是可变对象，painter 每帧读它们的当前值。
  _StormPainter({
    required this.frame,
    required this.strikes,
    required this.fallbackDrops,
    required this.density,
    required this.wind,
    required this.dark,
    required this.seed,
    required ValueNotifier<int> repaint,
    required this.skyShader,
    required this.rainShader,
    required this.skyUniforms,
    required this.rainUniforms,
  }) : super(repaint: repaint);

  final _StormFrame frame;
  final List<_Strike> strikes;
  final List<_FallbackDrop> fallbackDrops;
  final double density;
  final double wind;
  final bool dark;
  final double seed;
  final ui.FragmentShader? skyShader;
  final ui.FragmentShader? rainShader;
  final _SkyUniforms? skyUniforms;
  final _RainUniforms? rainUniforms;

  @override
  void paint(Canvas canvas, Size size) {
    // 布局还没完成时不画：此时 size 为 0，所有归一化坐标都没意义。
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final flash = frame.flash;

    // 1. 静态天幕：薄纱、底部雾与暗角，不含会随时间漂移的云层
    // 有着色器就交给 GPU；没有（老设备 / 后端被裁剪）就退回 Dart 渐变天空。
    if (skyShader != null && skyUniforms != null) {
      skyUniforms!.apply(
        canvasSize: size,
        densityValue: density,
        darkValue: dark ? 1.0 : 0.0,
      );
      canvas.drawRect(rect, Paint()..shader = skyShader!);
    } else {
      _paintFallbackSky(canvas, size, flash);
    }

    // 2. 闪电：在雨幕后面，雨丝从闪电前面划过才像真的
    for (final strike in strikes) {
      final opacityA = strike.boltOpacityAt(frame.time, 0);
      if (opacityA > 0.01) {
        strike.boltA?.paint(canvas, size, opacityA, dark: dark);
      }
      final opacityB = strike.boltOpacityAt(frame.time, 1);
      if (opacityB > 0.01) {
        strike.boltB?.paint(canvas, size, opacityB, dark: dark);
      }
    }

    // 3. 雨幕
    if (rainShader != null && rainUniforms != null) {
      rainUniforms!.apply(
        canvasSize: size,
        timeValue: frame.time,
        flashValue: flash,
        densityValue: density,
        windValue: wind,
        darkValue: dark ? 1.0 : 0.0,
        // 雨幕的种子故意错开 13.7：与天空共用同一颗会让雨格和云纹同步
        // 起伏，整屏像在「一起呼吸」，反而不自然。
        seedValue: seed + 13.7,
      );
      canvas.drawRect(rect, Paint()..shader = rainShader!);
    } else {
      _paintFallbackRain(canvas, size, flash);
    }

    // 4. 全屏闪光：压在雨幕之上，连雨丝一起被照亮
    // flash <= 0.002 肉眼已分辨不出，跳过整屏填充，省一次大矩形绘制。
    if (flash > 0.002) {
      _paintFlash(canvas, size, flash);
    }
  }

  void _paintFallbackSky(Canvas canvas, Size size, double flash) {
    final rect = Offset.zero & size;
    // 没有着色器时的「静态天幕」：只用一条三段线性渐变在上半屏压暗，
    // 便宜、静态，但足以让下面的闪电和雨看起来有天空。
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          (dark ? const Color(0xFF070D18) : const Color(0xFF45525F)).withValues(
            alpha: dark ? 0.52 : 0.26,
          ),
          (dark ? const Color(0xFF0C1626) : const Color(0xFF5D6A78)).withValues(
            alpha: dark ? 0.18 : 0.10,
          ),
          Colors.transparent,
        ],
        // 0.38 处开始变淡、0.8 处完全透明：把暗色限制在天空区域。
        stops: const <double>[0, 0.38, 0.8],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
    if (flash > 0.01) {
      // 闪光时在中心补一团径向光，代替着色器里「照亮云底」的效果。
      final origin = Offset(
        frame.flashPosition.dx * size.width,
        frame.flashPosition.dy * size.height,
      );
      final glow = Paint()
        ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver
        ..shader =
            RadialGradient(
              colors: <Color>[
                (dark ? const Color(0xFFE7EDFF) : const Color(0xFFAFC0E8))
                    .withValues(alpha: (0.10 * flash).clamp(0, 0.16)),
                Colors.transparent,
              ],
            ).createShader(
              Rect.fromCircle(center: origin, radius: size.longestSide * 0.7),
            );
      canvas.drawRect(rect, glow);
    }
  }

  void _paintFallbackRain(Canvas canvas, Size size, double flash) {
    final t = frame.time;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final baseColor = dark ? Colors.white : const Color(0xFF374D66);
    // 斜度 0.11 起步、随风力最多再加 0.32：无风时雨也不能完全垂直，
    // 否则像一条条竖线而不是雨。
    final slant = 0.11 + wind * 0.16;
    // 纵向多留 180px：雨丝在屏幕外生成、屏幕外消失，看不到「凭空出现」。
    final span = size.height + 180;
    for (final drop in fallbackDrops) {
      // 取模让雨滴在 span 内循环；速度约 190~550px/s，快的当近景。
      final travel = (drop.y * span + t * (75 + 210 * drop.speed)) % span;
      // 减 90 是把坐标从 [0, span) 平移到「屏幕上方半个余量」的区间。
      final y = travel - 90;
      // 横向随下落距离偏移形成斜线，取模宽度多留 25% 防止右侧缺雨。
      final x =
          (drop.x * size.width + y * slant * 0.7) %
          (size.width + size.width * 0.25);
      // 雨丝长度再乘 0.72~1.16：快的雨滴拖得更长，符合运动模糊的直觉。
      final length = drop.length * (0.72 + 0.42 * drop.speed);
      paint
        ..color = baseColor.withValues(
          // 闪光时每滴雨 +0.05 提亮（被封顶 0.9）：雨丝被雷电照亮。
          alpha: (drop.alpha * (dark ? 1.0 : 0.68) + flash * 0.05).clamp(
            0.0,
            0.9,
          ),
        )
        // 浅色主题下稍微加粗，否则深灰雨丝在白底上会细得看不见。
        ..strokeWidth = drop.width * (dark ? 1.0 : 1.15);
      canvas.drawLine(
        Offset(x, y),
        Offset(x + slant * length * 0.8, y + length),
        paint,
      );
    }
  }

  void _paintFlash(Canvas canvas, Size size, double flash) {
    final rect = Offset.zero & size;
    // 上限 1.6 而不是 frame 的 1.8：闪光已经很强时再提亮只会糊成一片白。
    final glowValue = flash.clamp(0.0, 1.6);
    if (dark) {
      // 深色：plus 叠加冷白，alpha 最多 0.17——整屏提亮但保留原有明暗。
      canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.plus
          ..color = const Color(0xFFDCE6FF)
              .withValues(alpha: (0.10 * glowValue).clamp(0.0, 0.17)),
      );
    } else {
      // 浅色界面上加色几乎没有效果，用一层很淡的冷色罩染代替
      canvas.drawRect(
        rect,
        Paint()
          ..color = const Color(0xFFB7C5E6)
              .withValues(alpha: (0.06 * glowValue).clamp(0.0, 0.10)),
      );
    }

    final origin = Offset(
      frame.flashPosition.dx * size.width,
      frame.flashPosition.dy * size.height,
    );
    final shader =
        RadialGradient(
          colors: <Color>[
            // 中心近白、0.34 处转成蓝紫、再散到透明：模拟雷电通道把空气
            // 电离出的冷色光斑，而不是一个均匀的亮圆。
            (dark ? Colors.white : const Color(0xFFE9EFFF)).withValues(
              alpha: (0.10 * glowValue).clamp(0.0, 0.16),
            ),
            const Color(0xFF8C9DFF)
                .withValues(alpha: (0.04 * glowValue).clamp(0.0, 0.08)),
            Colors.transparent,
          ],
          stops: const <double>[0, 0.34, 1],
        ).createShader(
          // 半径取长边 0.62：足够盖住整屏对角线的一半，看不出圆的边缘。
          Rect.fromCircle(center: origin, radius: size.longestSide * 0.62),
        );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = shader
        ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver,
    );
  }

  @override
  // 动画帧不经过这里（repaint 通道每帧都会重画）；这里只处理「重建 painter」
  // 时是否需要换一帧画面。strikes 用 identical 比引用：列表对象被复用，
  // 内容变化由 repaint 负责，不需要靠 shouldRepaint 发现。
  bool shouldRepaint(covariant _StormPainter oldDelegate) {
    return oldDelegate.density != density ||
        oldDelegate.wind != wind ||
        oldDelegate.dark != dark ||
        !identical(oldDelegate.skyShader, skyShader) ||
        !identical(oldDelegate.rainShader, rainShader) ||
        !identical(oldDelegate.strikes, strikes);
  }
}
