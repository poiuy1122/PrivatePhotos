// 设置页文案：分组标题、外观开关与滑杆、存储操作与提示、关于入口。
//
// 与 lib/pages/settings_page.dart 一一对应；存储路径类文案把路径作为参数
// 传入，页面不在这里拼字符串。语言行的「中文 / English / 跟随系统」
// 几个选项在 strings_common.dart，因为底部弹层和设置项共用。
import 'app_strings.dart';
import 'strings_common.dart';

/// 设置页专属文案。
extension SettingsStrings on AppStrings {
  // ---- 分组 ----
  String get settingsSectionGeneral => isZh ? '通用' : 'General';
  String get settingsSectionAppearance => isZh ? '外观' : 'Appearance';
  String get settingsSectionBackground => isZh ? '背景' : 'Background';
  String get settingsSectionAi => isZh ? 'AI 功能' : 'AI features';
  String get settingsSectionStorage => isZh ? '存储' : 'Storage';
  String get settingsSectionAbout => isZh ? '关于' : 'About';

  // ---- 外观：基础模式 ----
  String get settingsBaseMode => isZh ? '基础模式' : 'Base mode';
  String get settingsModeSystem => isZh ? '跟随系统' : 'System';
  String get settingsModeLight => isZh ? '浅色' : 'Light';
  String get settingsModeDark => isZh ? '深色' : 'Dark';

  // ---- 外观：氛围与材质 ----
  String get settingsMoonlightTheme => isZh ? '月光主题' : 'Moonlight theme';
  String get settingsMoonlight => isZh ? '月光' : 'Moonlight';
  String get settingsStars => isZh ? '星星' : 'Stars';
  String get settingsTwinkle => isZh ? '闪烁' : 'Twinkle';
  String get settingsMeteors => isZh ? '流星' : 'Meteors';
  String get settingsRate => isZh ? '频率' : 'Rate';
  String get settingsGlass => isZh ? '液体玻璃' : 'Liquid glass';
  String get settingsSnow => isZh ? '雪' : 'Snow';
  String get settingsSnowAmount => isZh ? '雪量' : 'Snowfall';
  String get settingsSnowSpeed => isZh ? '圆粒速度' : 'Flake speed';
  String get settingsSnowCrystalSpeed => isZh ? '冰晶速度' : 'Crystal speed';
  String get settingsSnowPalette => isZh ? '雪 2.0 配色' : 'Snow 2.0 palette';
  String get settingsStorm => isZh ? '雷雨' : 'Thunderstorm';
  String get settingsRain => isZh ? '雨量' : 'Rain';
  String get settingsWind => isZh ? '风力' : 'Wind';
  String get settingsAutoLightningOff =>
      isZh ? '自动闪电已关闭' : 'Auto lightning off';
  String get settingsSummonLightning => isZh ? '召唤闪电' : 'Summon lightning';
  String get settingsThunder => isZh ? '轰轰轰' : 'Rumble!';

  // ---- 背景 ----
  String get settingsBackgroundSubtitle => isZh
      ? '选择一张照片铺满页面；设置后会独立保存一份，删掉原图也不会影响背景'
      : 'Pick a photo to fill the page. A copy is saved, so deleting the '
            'original will not affect the background';
  String get settingsBackgroundSetSubtitle => isZh
      ? '已设置 · 收藏页与相册内页可在各自菜单里单独设置'
      : 'Set · Favorites and album pages can set their own in their menus';

  // ---- 存储 ----
  String get settingsStorageLocation => isZh ? '存储位置' : 'Storage location';
  String settingsPublicNote(String path) => isZh
      ? '$path\n系统相册不会显示这里的文件'
      : '$path\nThese files will not appear in the system gallery';
  String settingsPrivateNote(String path) => isZh
      ? '$path\n尚未获得「所有文件访问」权限，存在应用私有目录'
      : '$path\n"All files access" not granted; stored in the app private folder';
  String get settingsPublicFolder => isZh ? '公共目录' : 'Public folder';
  String get settingsPrivateFolder => isZh ? '私有目录' : 'Private folder';
  String settingsAllFilesTitle(bool granted) => granted
      ? (isZh ? '所有文件访问权限' : 'All files access')
      : (isZh ? '授予所有文件访问权限' : 'Grant all files access');
  String get settingsAllFilesGrantedPublic =>
      isZh ? '已授权，媒体保存在公共目录' : 'Granted; media is stored in the public folder';
  String get settingsAllFilesGrantedNotWritable => isZh
      ? '已授权，但公共目录暂不可写；点击可前往系统设置检查'
      : 'Granted, but the public folder is not writable; tap to check '
            'system settings';
  String get settingsAllFilesRevoked => isZh
      ? '权限已失效：文件仍在公共目录，点击重新授权'
      : 'Permission revoked: files remain in the public folder; tap to grant '
            'again';
  String settingsAllFilesNeeded(String path) =>
      isZh ? '授权后媒体会保存到 $path' : 'Media will be saved to $path after granting';
  String get settingsStorageUsed => isZh ? '已占用空间' : 'Space used';
  String settingsItemCount(int count) => isZh ? '$count 项内容' : itemCount(count);
  String get settingsClearThumbnails =>
      isZh ? '清理缩略图缓存' : 'Clear thumbnail cache';
  String get settingsClearThumbnailsSubtitle => isZh
      ? '删除为视频生成的小尺寸封面，不影响原文件'
      : 'Deletes generated video covers; original files are untouched';
  String get settingsRescan => isZh ? '重新扫描相册' : 'Rescan library';
  String get settingsRescanSubtitle => isZh
      ? '清理索引中已不存在的文件'
      : 'Removes index entries whose files no longer exist';
  String get settingsRecentlyDeletedSubtitle => isZh
      ? '保留 30 天，可恢复或彻底删除'
      : 'Kept for 30 days; restore or delete permanently';
  String settingsTrashCount(int count) => isZh ? '$count 项' : itemCount(count);

  // ---- 关于 ----
  String get settingsAboutTitle =>
      isZh ? '关于「PrivatePhotos」' : 'About PrivatePhotos';
  String settingsAboutSubtitle(String version) => isZh
      ? '版本 $version · 隐私说明与开源许可'
      : 'Version $version · Privacy and open-source licenses';
  String get settingsDeveloperSubtitle => isZh
      ? '异常日志、动画开关、崩溃演练与演示数据'
      : 'Error log, animation toggles, crash drill and demo data';
  String settingsFooter(String version) => isZh
      ? 'PrivatePhotos v$version · 本地优先'
      : 'PrivatePhotos v$version · Local-first';
  String settingsEasterEggHint(int remaining) => isZh
      ? '再点 $remaining 次发现彩蛋'
      : '$remaining more taps to reveal the easter egg';

  // ---- 存储说明 ----
  String get settingsMigrationNoteTitle =>
      isZh ? '迁移到公共目录后：' : 'After moving to the public folder: ';
  String get settingsMigrationNoteBody => isZh
      ? '应用内的照片、相册、收藏和最近删除都会原样保留；'
            '索引与文件一起迁移过去，之后应用只读写公共目录。'
      : 'Photos, albums, favorites and recently deleted items are preserved. '
            'The index moves together with the files, and the app only uses '
            'the public folder afterwards.';
  String get settingsRevokeNoteTitle =>
      isZh ? '取消权限后：' : 'After revoking permission: ';
  String get settingsRevokeNoteBody => isZh
      ? '公共目录里的文件原地保留；'
            '再次授权时，内部目录里的新内容会合并回公共目录,'
            '遇到同名文件自动加后缀。'
      : 'Files in the public folder stay where they are. After granting '
            'again, new content in the private folder is merged back, with a '
            'suffix added for name conflicts.';

  // ---- 操作提示 ----
  String get settingsOpenedSystemSettings => isZh
      ? '已打开系统设置；修改「所有文件访问」授权后返回应用即可'
      : 'System settings opened; change "All files access" and return to the app';
  String get settingsEnableAllFiles => isZh
      ? '请在系统设置里打开「所有文件访问」，返回后会自动合并到公共目录'
      : 'Enable "All files access" in system settings; returning will merge '
            'content into the public folder';
  String settingsSwitchedPublic(String path) =>
      isZh ? '已切换到公共目录 $path' : 'Switched to public folder $path';
  String get settingsPermissionRevokedPrivate => isZh
      ? '权限已取消，已切回应用内部目录'
      : 'Permission revoked; switched back to the app private folder';
  String get settingsStillPrivate =>
      isZh ? '仍在应用内部目录' : 'Still in the app private folder';
  String get settingsBackgroundCleared =>
      isZh ? '已清除背景图片' : 'Background image cleared';
  String get settingsBackgroundUpdated =>
      isZh ? '背景图片已更新' : 'Background image updated';
  String get settingsThumbnailsCleared =>
      isZh ? '缩略图缓存已清理' : 'Thumbnail cache cleared';
  String get settingsIndexRefreshed =>
      isZh ? '索引已刷新' : 'Library index refreshed';
  String get settingsMergeFailed =>
      isZh ? '合并到公共目录失败' : 'Failed to merge into the public folder';
  String get settingsNoPermission =>
      isZh ? '还没有获得权限' : 'Permission not granted yet';
}
