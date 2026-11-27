// 设置页：语言、外观、背景图片、存储维护与「关于」。
// 设置值不缓存在本页：开关与滑杆直接读写 GalleryRepository，由它通知
// 全局重建，因此这里与各网格页、氛围层之间不会出现状态副本。
// 存储类操作统一包进 _runBusy，串行执行并在对应行里显示转圈与成功/失败
// 提示，避免连点造成重复清理，或在索引读写时交叉触发；转圈占用行尾箭头
// 的位置，操作前后整张卡片的高度不变，页面不会上下跳。
// 入口：图片页右上角菜单与「相册还是空的」引导；「最近删除」一行跳转
// 到 trash_page.dart；「关于」分组里的「开发者测试」直接打开开发者页；
// 页面最底部的版本号连点 7 次打开隐藏的彩蛋页。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/ai/ai_provider.dart';
import '../services/gallery_repository.dart';
import '../theme/atmosphere/storm_signal.dart';
import '../theme/glass/glass_tokens.dart';
import '../utils/formatters.dart';
import '../widgets/ai/ai_settings_panel.dart';
import '../widgets/background_editor.dart';
import '../widgets/background_thumbnail.dart';
import '../widgets/glass_surface.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/snack.dart';
import 'about_page.dart';
import 'developer_page.dart';
import 'easter_egg_page.dart';
import 'trash_page.dart';

/// 设置：主题、背景、缓存与索引维护
///
/// 该页是应用内全部偏好的唯一入口：主题模式、氛围层参数、存储位置与
/// 索引维护动作都从这里触达，避免在各网格页重复摆放开关。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

/// 存储 / 索引类操作的类型：决定转圈画在哪一行。
///
/// 同一时刻只允许一个操作在跑（见 [_SettingsPageState._runBusy]），
/// 用枚举而不是布尔值是为了把「进行中」定位到具体入口。
enum _BusyAction {
  /// 申请「所有文件访问」并迁移到公共目录
  storageAccess,

  /// 清理缩略图缓存
  clearThumbnails,

  /// 重新扫描相册
  reload,
}

/// 设置页状态：只保存一个忙碌标记。
///
/// 可持久化的偏好都留在 [GalleryRepository] 中，本页不做本地副本，
class _SettingsPageState extends State<SettingsPage> {
  /// 正在执行的存储 / 索引操作；null 表示空闲。
  ///
  /// 只记「哪一行在跑」而不是一个布尔值：转圈要画在发起操作的那一行里，
  /// 其它行只降透明度。整页不加进度条，避免卡片高度变化把下方内容顶走。
  _BusyAction? _busyAction;

  /// 存储 / 索引类操作是否正在执行：为 true 时禁用入口。
  ///
  /// 这些动作都会读写磁盘，串行化可以避免重复点击叠加执行。
  bool get _working => _busyAction != null;

  /// 统一执行耗时操作：上锁 → 跑任务 → 提示结果 → 解锁。
  ///
  /// [action] 指定哪一行显示转圈；[doneText] 只在成功时弹出，
  /// [doneTextBuilder] 用于「结果取决于执行后状态」的场景（授权 / 撤销）。
  /// 异常就地转成「操作失败」提示，不再向上抛，避免未捕获异常打断页面。
  /// finally 里仍要判断 mounted：任务执行期间用户可能已经离开本页。
  Future<void> _runBusy(
    _BusyAction action,
    Future<void> Function() task,
    String doneText, {
    String Function()? doneTextBuilder,
  }) async {
    if (_working) return;
    setState(() => _busyAction = action);
    // 文案在 await 之前取好：任务结束后页面可能已切走或语言已切换，
    // 这里用的是发起操作那一刻的语言，提示语不会前后不一致。
    final s = AppStrings.of(context);
    try {
      await task();
      if (!mounted) return;
      showGallerySnack(context, doneTextBuilder?.call() ?? doneText);
    } catch (error) {
      if (!mounted) return;
      showGallerySnack(context, s.operationFailed(error));
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  /// 跳系统设置查看 / 申请「所有文件访问」，回来后重新检查授权状态。
  ///
  /// 还在内部目录时，拿到权限就合并到公共目录；已经在公共目录时如果
  /// 权限被撤销，仓库会切回内部目录继续运行（文件不搬），这里按结果
  /// 给出不同提示。
  Future<void> _requestStorageAccess() async {
    final repo = context.read<GalleryRepository>();
    // 先取出文案与提示通道：跨 await 之后再用 context 是不安全的。
    final s = AppStrings.of(context);
    final snack = GallerySnackChannel.of(context);
    final wasPublic = repo.storedInPublicDirectory;
    await repo.requestAllFilesAccess();
    if (!mounted) return;
    snack?.show(
      wasPublic ? s.settingsOpenedSystemSettings : s.settingsEnableAllFiles,
    );
    // 留出返回前台并看清提示的时间，然后再检查一次授权。
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    const publicPath = '/storage/emulated/0/PrivatePhotos';
    await _runBusy(
      _BusyAction.storageAccess,
      () async {
        await repo.refreshStorageAccess();
        if (repo.storedInPublicDirectory) return;
        // 权限没生效：还在内部目录，交给 _runBusy 统一提示失败。
        if (!wasPublic) {
          throw StateError(
            repo.hasAllFilesAccess
                ? s.settingsMergeFailed
                : s.settingsNoPermission,
          );
        }
        // 原本在公共目录、现在权限被撤销：已切回内部目录，属于正常结果。
      },
      s.settingsSwitchedPublic(publicPath),
      doneTextBuilder: () => repo.storedInPublicDirectory
          ? s.settingsSwitchedPublic(publicPath)
          : wasPublic
          ? s.settingsPermissionRevokedPrivate
          : s.settingsStillPrivate,
    );
  }

  /// 打开背景编辑器：全局配置写回仓库，返回后设置页自己也立刻换底图。
  Future<void> _editBackground() async {
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final result = await showBackgroundEditor(
      context,
      title: s.backgroundImage,
      initial: repo.backgroundSetting,
    );
    if (!mounted || result.cancelled) return;
    await repo.setBackgroundSetting(result.cleared ? null : result.setting);
    if (!mounted) return;
    showGallerySnack(
      context,
      result.cleared
          ? s.settingsBackgroundCleared
          : s.settingsBackgroundUpdated,
    );
  }

  /// 打开语言选择弹层；切换后立即生效，无需重启。
  ///
  /// 选中的值写回仓库，app.dart 的 Selector 监听 language 字段并重建
  /// AppStringsScope 与 MaterialApp.locale；本页自己也会因为 watch 仓库
  /// 立刻换成新语言。
  Future<void> _pickLanguage() async {
    final repo = context.read<GalleryRepository>();
    final current = repo.language;
    final picked = await showModalBottomSheet<AppLanguage>(
      context: context,
      // 避让刘海与手势条，弹层层级和封面选择弹层一致。
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _LanguagePickerSheet(current: current),
    );
    if (!mounted || picked == null || picked == current) return;
    await repo.setLanguage(picked);
    if (!mounted) return;
    // 提示用切换后的语言：选中文就显示中文确认，而不是停留在切换前的
    // 语言。作用域已经随仓库通知重建，这里重新取一份。
    final s = AppStrings.of(context);
    showGallerySnack(context, s.languageChanged(_languageEntryName(s, picked)));
  }

  /// 整页由一个 ListView 承载多个分组：通用（语言）、外观、背景、AI、
  /// 存储、关于。
  /// 设置项直接读写仓库，本页不保留副本；watch 让主题、存储位置、
  /// 回收站数量等变化立刻反映到界面。
  @override
  Widget build(BuildContext context) {
    final repo = context.watch<GalleryRepository>();
    final ai = maybeReadAi(context);
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);

    return PageBackdrop(
      // 全局背景图在设置页也生效，透明底才能让壁纸透出来
      setting: repo.backgroundSetting,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          // 标题栏保持全透明，滚动内容从栏下穿过
          title: Text(s.settingsTitle),
        ),
        body: ListView(
          // 左右 18 与其它页面统一；底部多留 30 给系统手势区。
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 30),
          children: [
            // 语言放在最上面：切完语言整页文案立刻变化，用户不用再往下找。
            _SectionLabel(text: s.settingsSectionGeneral),
            _Card(
              child: _SettingRow(
                icon: Icons.language_rounded,
                title: s.languageTitle,
                subtitle: _languageSubtitle(s, repo.language),
                onTap: _pickLanguage,
              ),
            ),
            const SizedBox(height: 22),
            _SectionLabel(text: s.settingsSectionAppearance),
            _Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.settingsBaseMode,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  // 三段文字都比较窄，显示选中勾会挤掉标签，故关掉。
                  SegmentedButton<ThemeModeSetting>(
                    showSelectedIcon: false,
                    segments: [
                      // 选项文案与顺序全部来自枚举，新增模式不必改这里。
                      for (final mode in ThemeModeSetting.values)
                        ButtonSegment<ThemeModeSetting>(
                          value: mode,
                          label: Text(_themeModeName(s, mode)),
                        ),
                    ],
                    selected: <ThemeModeSetting>{repo.themeModeSetting},
                    onSelectionChanged: (selection) =>
                        repo.setThemeModeSetting(selection.first),
                  ),
                  // 基础模式与主题开关之间留一点气口；下面的主题开关
                  // 都是 48 高的紧凑行。
                  const SizedBox(height: 8),
                  // 月光主题是带独立夜景层的外观开关：月白 / 月夜色板 +
                  // 三层月晕、星空与流星；与雪、雷雨可以同时开启。
                  _SwitchRow(
                    icon: Icons.brightness_2_outlined,
                    title: s.settingsMoonlightTheme,
                    value: repo.moonlightThemeEnabled,
                    onChanged: repo.setMoonlightThemeEnabled,
                  ),
                  if (repo.moonlightThemeEnabled) ...[
                    // 月光本体可单独关掉：只留星空与流星，夜景更干净。
                    _SwitchRow(
                      icon: Icons.nightlight_outlined,
                      title: s.settingsMoonlight,
                      value: repo.moonlightGlowEnabled,
                      onChanged: repo.setMoonlightGlowEnabled,
                    ),
                    _AtmosSlider(
                      label: s.settingsStars,
                      value: repo.moonlightStarCount.toDouble(),
                      min: 0,
                      max: 160,
                      divisions: 16,
                      decimals: 0,
                      onChanged: (value) =>
                          repo.setMoonlightStarCount(value.round()),
                    ),
                    _AtmosSlider(
                      label: s.settingsTwinkle,
                      value: repo.moonlightStarRate,
                      min: 0,
                      max: 3,
                      divisions: 30,
                      onChanged: repo.setMoonlightStarRate,
                    ),
                    _AtmosSlider(
                      label: s.settingsMeteors,
                      value: repo.moonlightMeteorCount.toDouble(),
                      min: 0,
                      max: 8,
                      divisions: 8,
                      decimals: 0,
                      onChanged: (value) =>
                          repo.setMoonlightMeteorCount(value.round()),
                    ),
                    _AtmosSlider(
                      label: s.settingsRate,
                      value: repo.moonlightMeteorRate.toDouble(),
                      min: 1,
                      max: 4,
                      divisions: 3,
                      decimals: 0,
                      onChanged: (value) =>
                          repo.setMoonlightMeteorRate(value.round()),
                    ),
                  ],
                  // 液体玻璃是「材质」开关，与基础明暗模式正交：浅色/深色
                  // 各有对应的玻璃色板，也能和下面的雪/雷雨叠加。
                  // 玻璃与雪同时开启时，玻璃色板优先。
                  _SwitchRow(
                    icon: Icons.water_drop_outlined,
                    title: s.settingsGlass,
                    value: repo.glassEnabled,
                    onChanged: repo.setGlassEnabled,
                  ),

                  _SwitchRow(
                    icon: Icons.ac_unit_rounded,
                    title: s.settingsSnow,
                    value: repo.snowEnabled,
                    onChanged: repo.setSnowEnabled,
                  ),
                  // 关闭时收起滑杆，避免在看不见效果的情况下调参数。
                  // 雪量 0.2（小雪）~3.0（更密的暴雪），divisions 取到
                  // 约 0.1 一档，滑起来才跟手；两层雪的粒子数都随它变。
                  if (repo.snowEnabled) ...[
                    _AtmosSlider(
                      label: s.settingsSnowAmount,
                      value: repo.snowDensity,
                      min: 0.2,
                      max: 3.0,
                      divisions: 28,
                      onChanged: repo.setSnowDensity,
                    ),
                    // 两种粒子分开调速：圆粒最高 2.0（慢雪到紧凑的雪），
                    // 冰晶仍可到 4.0（急促的雪）。
                    _AtmosSlider(
                      label: s.settingsSnowSpeed,
                      value: repo.snowSpeed,
                      min: 0.2,
                      max: 2.0,
                      divisions: 18,
                      onChanged: repo.setSnowSpeed,
                    ),
                    _AtmosSlider(
                      label: s.settingsSnowCrystalSpeed,
                      value: repo.snowCrystalSpeed,
                      min: 0.2,
                      max: 4.0,
                      divisions: 38,
                      onChanged: repo.setSnowCrystalSpeed,
                    ),
                    // 色板只换背景 / 卡片 / 弹层配色，不改变粒子形态。
                    _SwitchRow(
                      icon: Icons.palette_outlined,
                      title: s.settingsSnowPalette,
                      value: repo.snow2Palette,
                      onChanged: repo.setSnow2Palette,
                    ),
                  ],
                  _SwitchRow(
                    icon: Icons.thunderstorm_rounded,
                    title: s.settingsStorm,
                    value: repo.stormEnabled,
                    onChanged: repo.setStormEnabled,
                  ),
                  // 雨量 0.2~0.5、风力 0~2；频率 0 表示不自动落雷，
                  // 这时交给下面的「召唤闪电」按钮手动触发。
                  if (repo.stormEnabled) ...[
                    _AtmosSlider(
                      label: s.settingsRain,
                      value: repo.stormDensity,
                      min: 0.2,
                      max: 0.5,
                      divisions: 6,
                      onChanged: repo.setStormDensity,
                    ),
                    _AtmosSlider(
                      label: s.settingsWind,
                      value: repo.stormWind,
                      min: 0,
                      max: 2,
                      divisions: 20,
                      onChanged: repo.setStormWind,
                    ),
                    _AtmosSlider(
                      label: s.settingsRate,
                      value: repo.stormRate,
                      min: 0,
                      max: 2,
                      divisions: 20,
                      onChanged: repo.setStormRate,
                    ),
                    // 滑杆最小刻度是 0.1，所以 <=0.05 实际只可能是 0 档。
                    if (repo.stormRate <= 0.05)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, top: 2),
                        child: Text(
                          s.settingsAutoLightningOff,
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(left: 2, top: 2),
                      child: TextButton.icon(
                        onPressed: () {
                          requestLightning();
                          showGallerySnack(context, s.settingsThunder);
                        },
                        icon: const Icon(Icons.bolt_rounded, size: 18),
                        label: Text(
                          s.settingsSummonLightning,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 22),
            // 设置背景时会复制一份图片，删掉原图也不会影响已设置的背景。
            _SectionLabel(text: s.settingsSectionBackground),
            _Card(
              child: _SettingRow(
                icon: Icons.wallpaper_rounded,
                title: s.backgroundImage,
                subtitle: repo.backgroundSetting == null
                    ? s.settingsBackgroundSubtitle
                    : s.settingsBackgroundSetSubtitle,
                trailing: repo.backgroundSetting == null
                    ? null
                    : BackgroundThumbnail(
                        setting: repo.backgroundSetting,
                        size: 42,
                      ),
                onTap: _editBackground,
              ),
            ),
            // 非 Android / 测试环境没有 AI 服务，整块不出现。
            if (ai != null && ai.isSupported) ...[
              const SizedBox(height: 22),
              _SectionLabel(text: s.settingsSectionAi),
              _Card(child: AiSettingsPanel(service: ai)),
            ],
            const SizedBox(height: 22),
            _SectionLabel(text: s.settingsSectionStorage),
            _Card(
              child: Column(
                children: [
                  // 公共目录会写 .nomedia，避免这些文件被系统相册再收一遍；
                  // 私有目录是没拿到权限时的兜底，徽标用错误色提醒。
                  _SettingRow(
                    icon: Icons.folder_outlined,
                    title: s.settingsStorageLocation,
                    subtitle: repo.storedInPublicDirectory
                        ? s.settingsPublicNote(repo.rootPath)
                        : s.settingsPrivateNote(repo.rootPath),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color:
                            (repo.storedInPublicDirectory
                                    ? scheme.primary
                                    : scheme.error)
                                .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        repo.storedInPublicDirectory
                            ? s.settingsPublicFolder
                            : s.settingsPrivateFolder,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: repo.storedInPublicDirectory
                              ? scheme.primary
                              : scheme.error,
                        ),
                      ),
                    ),
                  ),
                  // 探测到公共目录（Android 设备）时，授权入口常驻：
                  // 授权成功、媒体迁到公共目录后也不再消失，用户随时可以
                  // 去系统设置查看或撤销；标题与说明按当前授权状态变化。
                  if (repo.publicRootPath.isNotEmpty) ...[
                    const Divider(height: 20),
                    _SettingRow(
                      icon: Icons.lock_open_rounded,
                      title: s.settingsAllFilesTitle(repo.hasAllFilesAccess),
                      subtitle: repo.hasAllFilesAccess
                          ? (repo.storedInPublicDirectory
                                ? s.settingsAllFilesGrantedPublic
                                : s.settingsAllFilesGrantedNotWritable)
                          : (repo.storedInPublicDirectory
                                ? s.settingsAllFilesRevoked
                                : s.settingsAllFilesNeeded(
                                    repo.publicRootPath,
                                  )),
                      // 忙碌时只禁用点击、不抽走箭头，行内布局保持稳定。
                      enabled: !_working,
                      busy: _busyAction == _BusyAction.storageAccess,
                      onTap: _requestStorageAccess,
                    ),
                    const SizedBox(height: 2),
                    const _StorageNote(),
                  ],
                  const Divider(height: 20),
                  // 与统计页同口径：索引里全部条目的大小之和。
                  _SettingRow(
                    icon: Icons.storage_rounded,
                    title: s.settingsStorageUsed,
                    subtitle: s.settingsItemCount(repo.itemCount),
                    trailing: Text(
                      formatBytes(repo.totalBytes),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Divider(height: 20),
                  // 缓存是派生数据，删掉后按需重建，原文件不受影响。
                  _SettingRow(
                    icon: Icons.cleaning_services_outlined,
                    title: s.settingsClearThumbnails,
                    subtitle: s.settingsClearThumbnailsSubtitle,
                    enabled: !_working,
                    busy: _busyAction == _BusyAction.clearThumbnails,
                    onTap: () => _runBusy(
                      _BusyAction.clearThumbnails,
                      repo.clearThumbnailCache,
                      s.settingsThumbnailsCleared,
                    ),
                  ),
                  const Divider(height: 20),
                  // load 会重读磁盘索引，执行期间由行尾转圈占位。
                  _SettingRow(
                    icon: Icons.sync_rounded,
                    title: s.settingsRescan,
                    subtitle: s.settingsRescanSubtitle,
                    enabled: !_working,
                    busy: _busyAction == _BusyAction.reload,
                    onTap: () => _runBusy(
                      _BusyAction.reload,
                      repo.reload,
                      s.settingsIndexRefreshed,
                    ),
                  ),
                  const Divider(height: 20),
                  // 30 天保留期定义在 TrashEntry.retention，过期条目由仓库清理。
                  _SettingRow(
                    icon: Icons.delete_sweep_outlined,
                    title: s.recentlyDeleted,
                    subtitle: s.settingsRecentlyDeletedSubtitle,
                    trailing: Text(
                      s.settingsTrashCount(repo.trashCount),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    // 返回时不必手动刷新：回收站数量走仓库通知，本页 watch 即可。
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (context) => const TrashPage(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            // 版本号、存储路径和功能介绍都收进了独立页面；设置页底部只留
            // 「关于」与「开发者测试」两行，不再被一长串路径占掉半屏。
            _SectionLabel(text: s.settingsSectionAbout),
            _Card(
              child: Column(
                children: [
                  _SettingRow(
                    icon: Icons.info_outline_rounded,
                    title: s.settingsAboutTitle,
                    subtitle: s.settingsAboutSubtitle(kAppVersion),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AboutPage(),
                      ),
                    ),
                  ),
                  const Divider(height: 20),
                  // 开发者页不再隐藏：直接给一行入口，方便随时排查问题。
                  _SettingRow(
                    icon: Icons.developer_mode_rounded,
                    title: s.developerTools,
                    subtitle: s.settingsDeveloperSubtitle,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DeveloperPage(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 隐藏的彩蛋入口：整页最底部的版本号连点 7 次打开彩蛋页。
            const SizedBox(height: 26),
            const Center(child: _EasterEggEntry()),
          ],
        ),
      ),
    );
  }
}

/// 隐藏的彩蛋入口：底部版本号连续点 7 次打开彩蛋页。
///
/// 计数在 2 秒无操作后归零，避免用户平时零星点击慢慢攒到 7 次；
/// 第 4 次起在版本号下方显示剩余次数，而不是弹 SnackBar——SnackBar 会
/// 浮在屏幕底部，正好盖住这个入口，后续点击会全部被它吃掉。
class _EasterEggEntry extends StatefulWidget {
  const _EasterEggEntry();

  @override
  State<_EasterEggEntry> createState() => _EasterEggEntryState();
}

class _EasterEggEntryState extends State<_EasterEggEntry> {
  /// 目标连击次数；7 次是常见的隐藏入口手势，误触概率低。
  static const int _requiredTaps = 7;

  int _taps = 0;
  bool _showHint = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _onTap() {
    _resetTimer?.cancel();
    setState(() {
      _taps++;
      _showHint = _taps >= 4;
    });
    if (_taps >= _requiredTaps) {
      _resetTimer?.cancel();
      setState(() {
        _taps = 0;
        _showHint = false;
      });
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const EasterEggPage()));
      return;
    }
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() {
        _taps = 0;
        _showHint = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.settingsFooter(kAppVersion),
              style: TextStyle(
                fontSize: 10.5,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ),
            if (_showHint)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  s.settingsEasterEggHint(_requiredTaps - _taps),
                  style: TextStyle(
                    fontSize: 10,
                    color: scheme.primary.withValues(alpha: 0.85),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 存储说明：解释「迁到公共目录后应用内内容怎样」与「导入的系统相册
/// 内容落在哪里」。
///
/// 这两件事最容易让人犹豫：搬家后相册、收藏、最近删除会不会丢；导入后
/// 系统相册里会不会多出一份。说明放在授权入口正下方，点之前就能看到。
class _StorageNote extends StatelessWidget {
  const _StorageNote();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final style = TextStyle(
      fontSize: 11,
      height: 1.55,
      color: scheme.onSurfaceVariant,
    );
    const lead = TextStyle(fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: s.settingsMigrationNoteTitle, style: lead),
                TextSpan(text: s.settingsMigrationNoteBody),
              ],
            ),
            style: style,
          ),
          const SizedBox(height: 7),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: s.settingsRevokeNoteTitle, style: lead),
                TextSpan(text: s.settingsRevokeNoteBody),
              ],
            ),
            style: style,
          ),
        ],
      ),
    );
  }
}

/// 分组小标题：小字号加粗 + 弱化配色，只做分段，不抢卡片内容。
class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 设置分组的圆角底卡：统一内边距、圆角与半透明底色。
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 卡片的圆角底色是 DecoratedBox；ListTile 的水波纹需要更近的
    // Material 祖先，否则会画在卡片背后（Flutter 调试模式会报警告）。
    final content = Material(type: MaterialType.transparency, child: child);
    // GlassSurface 在普通主题下自动退回「45% 容器色」，玻璃主题下只画
    // 配色与描线；圆角仍按原样保留 20，玻璃主题才多给 2px，和玻璃面板的
    // 圆角语言对齐。
    final glass = GlassTokens.maybeOf(context) != null;
    return GlassSurface(
      radius: glass ? 22 : 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: content,
    );
  }
}

/// 一行设置项：图标 + 标题/说明 + 右侧附加控件。
///
/// [onTap] 为空表示纯展示，不画尾部箭头；[enabled] 为 false 时只禁用
/// 点击并降透明度，箭头仍保留——忙碌时抽走箭头会改变文字可用宽度，
/// 副标题可能重新折行，行高跟着跳。[busy] 把尾部箭头原地换成同尺寸的
/// 转圈，整张卡片的高度在操作前后保持一致。
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// 是否接受点击；false 时压暗整行，但保持现有布局。
  final bool enabled;

  /// 是否在这一行的尾部显示转圈（替换箭头，占位尺寸一致）。
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedOpacity(
      // 忙碌行本身不压暗：转圈要看得清；其它行淡出，明确「暂时不可点」。
      opacity: enabled || busy ? 1.0 : 0.5,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(icon, size: 19, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: trailing!,
                ),
              ],
              // 可点击的行固定占住 18px 的尾部槽位：忙碌时换成转圈、
              // 禁用时只压暗，槽位宽度始终一致，换状态不会引起行内重排。
              if (onTap != null || busy) ...[
                const SizedBox(width: 4),
                SizedBox(
                  width: 18,
                  height: 18,
                  child: busy
                      ? CircularProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: AppStrings.of(context).processing,
                        )
                      : Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 外观开关的紧凑行：图标 + 标题 + 开关。
///
/// 外观区的主题开关不再带说明文字；固定 48 的行高让四行等高排列，
/// 也避免空 subtitle 仍占一行、把卡片撑得过松。整行可点，开关本身
/// 也保留独立的点击区域。
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            Icon(icon, size: 18, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 13))),
            Switch.adaptive(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ],
        ),
      ),
    );
  }
}

/// 主题模式的展示名。
///
/// ThemeModeSetting 里保存的是中文 label，这里按当前语言重新映射，
/// 避免数据层为英文再存一份展示字段。枚举顺序不变，分段按钮直接复用。
String _themeModeName(AppStrings s, ThemeModeSetting mode) => switch (mode) {
  ThemeModeSetting.system => s.settingsModeSystem,
  ThemeModeSetting.light => s.settingsModeLight,
  ThemeModeSetting.dark => s.settingsModeDark,
};

/// 语言选项的展示名（含「跟随系统」）。
String _languageEntryName(AppStrings s, AppLanguage language) =>
    switch (language) {
      AppLanguage.system => s.languageSystem,
      AppLanguage.zh => s.languageZh,
      AppLanguage.en => s.languageEn,
    };

/// 设置行副标题：显式语言直接显示名字；跟随系统时补上实际生效的语言，
/// 用户不打开弹层也能知道当前是中文还是英文。
String _languageSubtitle(AppStrings s, AppLanguage setting) {
  if (setting != AppLanguage.system) return _languageEntryName(s, setting);
  final effective = AppStrings.resolve(
    setting,
    WidgetsBinding.instance.platformDispatcher.locale,
  );
  return s.languageFollowedBy(effective.isZh ? s.languageZh : s.languageEn);
}

/// 语言选择底部弹层：三档单选，点一行立即选中并关闭。
///
/// 与设置页其它选项不同，这里没有「确定」按钮：语言切换是即时生效、
/// 可逆的，选中结果马上能在整页看到，多一步确认反而拖慢操作。
class _LanguagePickerSheet extends StatelessWidget {
  const _LanguagePickerSheet({required this.current});

  /// 当前设置值（不是解析后的实际语言）；用来画选中勾。
  final AppLanguage current;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // 只解析「跟随系统」这一档会生效的语言。不能用 current 解析：
    // 当前是显式中文时，系统语言的预览不该跟着变成中文。
    final systemStrings = AppStrings.resolve(
      AppLanguage.system,
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.languageTitle,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            for (final language in AppLanguage.values)
              _LanguageOptionRow(
                label: _languageEntryName(s, language),
                // 跟随系统时在下方标出实际生效的语言，选之前就能预览。
                note: language == AppLanguage.system
                    ? (systemStrings.isZh ? s.languageZh : s.languageEn)
                    : null,
                selected: language == current,
                onTap: () => Navigator.of(context).pop(language),
              ),
          ],
        ),
      ),
    );
  }
}

/// 语言弹层里的一行：名称 +（可选）生效语言 + 选中勾。
class _LanguageOptionRow extends StatelessWidget {
  const _LanguageOptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.note,
  });

  final String label;
  final String? note;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  if (note != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      note!,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // 勾固定占 20px：未选中时留白，切换选中状态不会让整行文字位移。
            SizedBox(
              width: 20,
              height: 20,
              child: selected
                  ? Icon(Icons.check_rounded, size: 20, color: scheme.primary)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// 一组「标签 + 滑杆 + 数值」的紧凑行，用于氛围参数。
///
/// 数值默认保留一位小数，与滑杆刻度对齐；数量 / 频率这类整数项传
/// [decimals] = 0 显示整数。[value] 会先 clamp 再传给 Slider——它要求
/// 值落在 [min] 和 [max] 之间，越界会直接断言失败。
class _AtmosSlider extends StatelessWidget {
  const _AtmosSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.decimals = 1,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  /// 数值显示的小数位数；整数项（流星数量 / 频率）用 0。
  final int decimals;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        children: [
          SizedBox(
            // 标签列定宽，几个滑杆的轨道才能上下对齐；86 能同时放下
            // 「冰晶速度」和英文的「Crystal speed」，不会折成两行。
            width: 86,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              label: value.toStringAsFixed(decimals),
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            // 数值列定宽，避免位数变化（0.9 / 1.0）时轨道左右抖动。
            width: 30,
            child: Text(
              value.toStringAsFixed(decimals),
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
