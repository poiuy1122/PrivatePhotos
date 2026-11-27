// 应用主骨架：底部导航 + 两个主页面（照片时间线 / 相册列表）。
//
// 与其它页面的关系：lib/app.dart 把 HomeShell 作为 MaterialApp 的 home，
// 这一层只管「切页 + 手势让路」，不持有业务数据；时间线页与相册页各自
// 通过 Provider 读取 GalleryRepository。
//
// 关键取舍：用 PageView 而不是 IndexedStack，是为了保留左右滑动翻页；
// 代价是两个页面一直常驻，所以「什么时候禁止翻页」必须集中在这一层。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/gallery_repository.dart';
import '../utils/app_state.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/sliding_nav.dart';
import 'albums_page.dart';
import 'timeline_page.dart';

/// 应用主框架：图片 / 相册 两个页面 + 底部滑块导航
///
/// 页面顺序与 [SlidingNavBar.items] 一一对应（0 = 图片，1 = 相册），
/// 以后加页面时两处顺序必须一起改，否则滑动与点按会对不上。
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.initialTab = 0});

  /// 初始页下标；越界值在 [_HomeShellState.initState] 里夹到 0~1。
  final int initialTab;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

/// 只保存「当前是哪一页」：页面数据不放这里，
/// 子页面通过 Provider 自己监听仓库变化。
class _HomeShellState extends State<HomeShell> {
  /// 两个主页面共用的分页控制器；State 销毁时必须释放，否则会泄漏。
  late final PageController _controller;

  /// 当前页下标；手指滑动切页时由 onPageChanged 回写，和 PageView 保持同步。
  late int _index;

  @override
  void initState() {
    super.initState();
    // 夹到 0~1：外部传进来的下标越界时，PageView 首帧没有页面可显示
    _index = widget.initialTab.clamp(0, 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    // 先释放控制器：避免页面切走的动画回调在 State 拆掉后还触发
    _controller.dispose();
    super.dispose();
  }

  /// 点底部导航切页：先改状态让导航滑块立刻动，再让 PageView 跟过去。
  ///
  /// 用 animateToPage 而不是 jumpToPage，两段动画才能同时开始、同时停下。
  void _goTo(int index) {
    // 切页前先收起键盘：避免输入框的焦点跨页保留，键盘跟着手指跑到另一页。
    FocusManager.instance.primaryFocus?.unfocus();
    // 点的是当前页：直接忽略，省掉一次无意义的动画与整页重建
    if (index == _index) return;
    setState(() => _index = index);
    _controller.animateToPage(
      index,
      // 320ms / easeOutCubic 与 SlidingNavBar 的滑块动画参数一致
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    // watch 而不是 select：背景图片被删除 / 恢复时也要立刻退回底色或重新显示。
    // 左右切页时这一层不动，壁纸固定，不会跟着 PageView 一起滑走。
    final background = context.watch<GalleryRepository>().backgroundSetting;
    return Scaffold(
      body: PageBackdrop(
        setting: background,
        child: Stack(
          children: [
            // 只把 PageView 包进 ListenableBuilder：锁开关变化时只重建翻页组件
            ListenableBuilder(
              // 选择态与双指捏合期间都锁住左右翻页：
              // 否则双指缩放会被 PageView 的横向拖拽抢走，出现「捏合顺带切页」。
              listenable: Listenable.merge(<Listenable>[
                kSwipeLock,
                kPinchLock,
              ]),
              builder: (context, child) {
                final locked = kSwipeLock.value || kPinchLock.value;
                return PageView(
                  controller: _controller,
                  // 锁定时禁用拖拽翻页，但 animateToPage 仍然有效，
                  // 所以点底部导航照样能切页
                  physics: locked
                      ? const NeverScrollableScrollPhysics()
                      : const BouncingScrollPhysics(),
                  // 手指滑到新页也要回写，否则底部滑块会停在旧位置；
                  // 同时收起键盘，避免输入框焦点跟着手指跑到另一页。
                  onPageChanged: (index) {
                    FocusManager.instance.primaryFocus?.unfocus();
                    setState(() => _index = index);
                  },
                  // 顺序必须与 SlidingNavBar.items 一致：0 图片、1 相册
                  children: const [TimelinePage(), AlbumsPage()],
                );
              },
            ),
            // 导航条叠在内容之上（不放进 bottomNavigationBar）：
            // 这样页面内容能一直铺到屏幕底部，由各页自己在列表末尾留白避让。
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                // 只避让底部手势区；顶部安全区交给各页自己的 AppBar 处理
                top: false,
                child: SlidingNavBar(index: _index, onSelected: _goTo),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
