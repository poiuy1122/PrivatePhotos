// 把本项目内置的 LiteRT-LM 安卓原生库解压到 flutter_edge_ai_litertlm 的
// pub 缓存目录，避免构建时访问被墙的 github.com。
//
// 用法（项目根目录）：
//   dart run tool/setup_litertlm_android.dart
//
// 只在原生库缺失时执行；已存在则直接返回。换机器、`flutter pub cache
// repair` 或升级 flutter_edge_ai_litertlm 之后需要重新跑一次。
import 'dart:convert';
import 'dart:io';

const _archivePath = 'third_party/litertlm/litertlm-android_arm64.tar.gz';
const _packageName = 'flutter_edge_ai_litertlm';
const _prebuiltSuffix = 'native/litert_lm/prebuilt/android_arm64';
const _mainLib = 'libLiteRtLm.so';

Future<void> main() async {
  final archive = File(_archivePath);
  if (!archive.existsSync()) {
    stderr.writeln('缺少 $_archivePath，无法安装安卓原生库。');
    exit(1);
  }

  final packageRoot = _resolvePackageRoot();
  if (packageRoot == null) {
    stderr.writeln('找不到 $_packageName；请先执行 flutter pub get。');
    exit(1);
  }

  final dest = Directory(
    '${packageRoot.path}${Platform.pathSeparator}'
    '${_prebuiltSuffix.replaceAll('/', Platform.pathSeparator)}',
  );
  final mainLib = File('${dest.path}${Platform.pathSeparator}$_mainLib');
  if (mainLib.existsSync()) {
    stdout.writeln('安卓原生库已就绪：${dest.path}');
    return;
  }

  dest.createSync(recursive: true);
  // 用相对归档名 + -C 目标目录：Windows 盘符里的冒号不会被 GNU tar
  // 当成「远程主机」。GNU tar 与 Windows 自带 bsdtar 都接受这组参数。
  final result = Process.runSync('tar', <String>[
    '-xzf',
    archive.uri.pathSegments.last,
    '-C',
    dest.path,
  ], workingDirectory: archive.parent.path);
  if (result.exitCode != 0) {
    stderr
      ..writeln('解压失败：')
      ..writeln(result.stdout)
      ..writeln(result.stderr);
    exit(result.exitCode);
  }
  if (!mainLib.existsSync()) {
    stderr.writeln('解压完成但缺少 $_mainLib：${dest.path}');
    exit(1);
  }
  stdout.writeln('安卓原生库已安装：${dest.path}');
}

Directory? _resolvePackageRoot() {
  final config = File('.dart_tool${Platform.pathSeparator}package_config.json');
  if (!config.existsSync()) return null;
  try {
    final json = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
    final packages = json['packages'];
    if (packages is! List) return null;
    for (final raw in packages) {
      if (raw is! Map) continue;
      if (raw['name'] != _packageName) continue;
      final root = raw['rootUri'];
      if (root is! String) return null;
      return Directory.fromUri(config.absolute.uri.resolve(root));
    }
  } catch (error) {
    stderr.writeln('读取 package_config.json 失败：$error');
  }
  return null;
}
