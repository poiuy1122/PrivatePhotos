// 按仓库里的氛围设置组装 [AtmosphereOverlay]。
//
// 位置：lib/widgets/，被 lib/app.dart（全局氛围）与
// lib/pages/viewer_page.dart（看图页的局部氛围）共用。
// 为什么抽出这一层：两处必须使用完全相同的开关与参数，否则看图页里透出来
// 的雪 / 月光 / 雷雨会和其它页面不一致；集中在这里后，新增氛围参数只需要
// 改一处。
//
// 只读取传入的仓库快照，不自己 watch：调用方决定何时重建。
import 'package:material_ui/material_ui.dart';

import '../services/gallery_repository.dart';
import '../theme/atmosphere/atmosphere_layer.dart';
import '../utils/app_state.dart';

/// 把 [GalleryRepository] 里的氛围开关翻译成一层氛围动画。
///
/// [child] 通常是空画布（氛围层要画在它上面）或页面内容；没有开启任何
/// 氛围时原样返回 [child]，不额外建 Stack。
class ThemeAtmosphere extends StatelessWidget {
  const ThemeAtmosphere({
    super.key,
    required this.repository,
    required this.child,
  });

  /// 当前仓库：只读取氛围相关的 getter，不监听也不修改。
  final GalleryRepository repository;

  /// 氛围层画在这个部件之上（或原样返回）。
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final repo = repository;
    // 雪与月光都按当前明暗挑颜色；看图和主界面共用同一套判断。
    final dark = Theme.of(context).brightness == Brightness.dark;
    // 开发者页的全局暂停：只切换 paused 参数，氛围层 State 不重建，
    // 因而能停在当前相位；恢复时也从原处继续。
    return ValueListenableBuilder<bool>(
      valueListenable: kAtmospherePaused,
      builder: (context, paused, _) => AtmosphereOverlay(
        snow: repo.snowEnabled,
        density: repo.snowDensity,
        snowSpeed: repo.snowSpeed,
        snowCrystalSpeed: repo.snowCrystalSpeed,
        moonlight: repo.moonlightThemeEnabled,
        moonlightGlow: repo.moonlightGlowEnabled,
        moonlightStarCount: repo.moonlightStarCount,
        moonlightStarRate: repo.moonlightStarRate,
        moonlightMeteorCount: repo.moonlightMeteorCount,
        moonlightMeteorRate: repo.moonlightMeteorRate,
        storm: repo.stormEnabled,
        stormDensity: repo.stormDensity,
        stormWind: repo.stormWind,
        stormRate: repo.stormRate,
        dark: dark,
        paused: paused,
        child: child,
      ),
    );
  }
}
