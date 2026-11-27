import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/utils/album_card_layout.dart';

/// 除默认样式外，所有样式都走自由照片排版。
const _photoStyles = <AlbumCardStyle>[
  AlbumCardStyle.stacked,
  AlbumCardStyle.fan,
  AlbumCardStyle.scatter,
  AlbumCardStyle.collage,
  AlbumCardStyle.film,
  AlbumCardStyle.carousel,
  AlbumCardStyle.staircase,
  AlbumCardStyle.spiral,
  AlbumCardStyle.cube,
  AlbumCardStyle.waterfall,
  AlbumCardStyle.accordion,
  AlbumCardStyle.focusGrid,
  AlbumCardStyle.vinyl,
  AlbumCardStyle.stamp,
  AlbumCardStyle.windowsFolder,
];

void main() {
  test('每种样式都使用传入的全部照片，封面始终最后绘制', () {
    for (final style in _photoStyles) {
      for (final backs in <int>[0, 1, 4, 60]) {
        final prints = albumCardPrints(
          style,
          backPhotoCount: backs,
          seed: 1234,
        );
        // 即使没有底片也至少有一层封面，空相册才画得出占位图。
        expect(prints.length, backs + 1, reason: '${style.name} / $backs');
        expect(prints.map((print) => print.photoIndex).toSet(), <int>{
          for (var index = 0; index <= backs; index++) index,
        }, reason: '${style.name} / $backs 的照片下标不能重复或遗漏');
        expect(prints.last.isCover, isTrue, reason: '${style.name} 封面未置顶');
      }
    }
  });

  test('默认样式不参与自由排版', () {
    expect(
      albumCardPrints(AlbumCardStyle.classic, backPhotoCount: 8, seed: 3),
      isEmpty,
    );
  });

  test('所有照片样式都能把照片摆到中心之外、做出旋转或斜切，并在按住时移动', () {
    for (final style in _photoStyles) {
      final prints = albumCardPrints(style, backPhotoCount: 11, seed: 99);
      final offCenter = prints.any(
        (print) => (print.center - const Offset(0.5, 0.5)).distance > 0.04,
      );
      final transformed = prints.any(
        (print) =>
            print.turns.abs() > 0.004 ||
            print.skewX.abs() > 0.05 ||
            print.skewY.abs() > 0.05,
      );
      final movesOnPress = prints.any(
        (print) =>
            (print.pressedCenter - print.center).distance > 0.005 ||
            (print.pressedTurns - print.turns).abs() > 0.002 ||
            (print.pressedWidth - print.width).abs() > 0.005 ||
            (print.pressedSkewX - print.skewX).abs() > 0.01 ||
            (print.pressedSkewY - print.skewY).abs() > 0.01,
      );
      expect(offCenter, isTrue, reason: '${style.name} 没有离开中心的照片');
      expect(transformed, isTrue, reason: '${style.name} 没有旋转 / 斜切的照片');
      expect(movesOnPress, isTrue, reason: '${style.name} 按住时没有变化');
    }
  });

  test('同一种子的摆法完全稳定，不同种子会得到不同摆法', () {
    // 立方 / 扇形 / 阶梯堆只由照片数量与固定几何决定，不使用种子；
    // 这里检查其余带随机感的样式。
    const seededStyles = <AlbumCardStyle>[
      AlbumCardStyle.stacked,
      AlbumCardStyle.scatter,
      AlbumCardStyle.collage,
      AlbumCardStyle.film,
      AlbumCardStyle.carousel,
      AlbumCardStyle.waterfall,
      AlbumCardStyle.accordion,
      AlbumCardStyle.focusGrid,
      AlbumCardStyle.spiral,
      AlbumCardStyle.vinyl,
      AlbumCardStyle.stamp,
    ];
    for (final style in seededStyles) {
      final first = albumCardPrints(style, backPhotoCount: 8, seed: 7);
      final again = albumCardPrints(style, backPhotoCount: 8, seed: 7);
      for (var index = 0; index < first.length; index++) {
        expect(first[index].center, again[index].center, reason: style.name);
        expect(first[index].turns, again[index].turns, reason: style.name);
      }

      final other = albumCardPrints(style, backPhotoCount: 8, seed: 8);
      final differs = <int>[
        for (var index = 0; index < first.length; index++)
          if (first[index].center != other[index].center ||
              first[index].turns != other[index].turns)
            index,
      ];
      expect(differs, isNotEmpty, reason: '${style.name} 换了种子却没有变化');
    }
  });

  test('立方样式有两个斜切面，按住会展开成平面', () {
    final prints = albumCardPrints(
      AlbumCardStyle.cube,
      backPhotoCount: 8,
      seed: 1,
    );
    expect(prints.length, 9);
    expect(prints.last.isCover, isTrue);
    final top = prints.firstWhere((print) => print.skewX.abs() > 0.5);
    final right = prints.firstWhere((print) => print.skewY.abs() > 0.5);
    expect(top.pressedSkewX, 0);
    expect(right.pressedSkewY, 0);
    // 顶面 / 右面都通过位置与尺寸变化参与展开
    expect((top.pressedCenter - top.center).distance, greaterThan(0.03));
    expect((right.pressedCenter - right.center).distance, greaterThan(0.03));
  });

  test('扇形按住时展开幅度接近静止的两倍', () {
    final prints = albumCardPrints(
      AlbumCardStyle.fan,
      backPhotoCount: 8,
      seed: 9,
    );
    final backs = prints.where((print) => !print.isCover).toList();
    final restMax = backs
        .map((print) => print.turns.abs())
        .reduce((a, b) => a > b ? a : b);
    final pressedMax = backs
        .map((print) => print.pressedTurns.abs())
        .reduce((a, b) => a > b ? a : b);
    expect(pressedMax, greaterThan(restMax * 1.8));
    // 扇形使用拍立得白框，扩展开时照片本身也会略微变大。
    expect(backs.every((print) => print.polaroid), isTrue);
    expect(backs.every((print) => print.pressedWidth > print.width), isTrue);
  });

  test('阶梯堆封面居中放大，底照片全在主图对角线下方，按住台阶抽长', () {
    final prints = albumCardPrints(
      AlbumCardStyle.staircase,
      backPhotoCount: 8,
      seed: 1,
    );
    final cover = prints.last;
    final backs = prints.where((print) => !print.isCover).toList()
      ..sort((a, b) => a.photoIndex.compareTo(b.photoIndex));

    // 主图（封面）压在卡片正中，并且比上一版更大；按住也不离开中心。
    expect(cover.center.dx, closeTo(0.5, 0.001));
    expect(cover.center.dy, closeTo(0.5, 0.001));
    expect(cover.pressedCenter.dx, closeTo(0.5, 0.001));
    expect(cover.pressedCenter.dy, closeTo(0.5, 0.001));
    expect(cover.width, greaterThanOrEqualTo(0.64));

    // 静止：所有底照片都朝右下方错开，层数越深离封面越远；
    // 每张照片都比上一版的 0.58 × 0.68 更大。
    for (final print in backs) {
      expect(print.width, greaterThanOrEqualTo(0.64));
      expect(print.center.dx, greaterThan(0.5));
      expect(print.center.dy, greaterThan(0.5));
      // 纵向错步始终大于横向，照片中心落在主图对角线的下侧，
      // 主图对角线上方不会再出现底照片。
      expect(
        print.center.dy - 0.5,
        greaterThan((cover.height / cover.width) * (print.center.dx - 0.5)),
      );
    }
    for (var index = 1; index < backs.length; index++) {
      expect(backs[index].center.dx, greaterThan(backs[index - 1].center.dx));
      expect(backs[index].center.dy, greaterThan(backs[index - 1].center.dy));
    }
    // 放大后的整叠台阶仍不越出卡片。
    for (final print in prints) {
      expect(print.center.dx - print.width / 2, greaterThanOrEqualTo(0));
      expect(print.center.dx + print.width / 2, lessThanOrEqualTo(1));
      expect(print.center.dy - print.height / 2, greaterThanOrEqualTo(0));
      expect(print.center.dy + print.height / 2, lessThanOrEqualTo(1));
    }
    // 按住：底照片沿同一条对角线继续下移、全部摆正，封面留在中间；
    // 展开后的整叠同样收在卡片内。
    for (final print in backs) {
      expect(print.pressedCenter.dx, greaterThan(print.center.dx));
      expect(print.pressedCenter.dy, greaterThan(print.center.dy));
      expect(print.pressedTurns, 0);
      expect(
        print.pressedCenter.dx - print.pressedWidth / 2,
        greaterThanOrEqualTo(0),
      );
      expect(
        print.pressedCenter.dx + print.pressedWidth / 2,
        lessThanOrEqualTo(1),
      );
      expect(
        print.pressedCenter.dy - print.pressedHeight / 2,
        greaterThanOrEqualTo(0),
      );
      expect(
        print.pressedCenter.dy + print.pressedHeight / 2,
        lessThanOrEqualTo(1),
      );
    }
  });

  test('文件夹样式的照片层层压住，按住时主图向下滑出、背后的照片向上抽出', () {
    final prints = albumCardPrints(
      AlbumCardStyle.windowsFolder,
      backPhotoCount: 12,
      seed: 1,
    );
    expect(prints, hasLength(13));
    expect(prints.last.isCover, isTrue);

    final cover = prints.last;
    final backs = prints.where((print) => !print.isCover).toList();
    // 静止：封面位置偏下，靠后的层依次更高、左右交替露角。
    expect(cover.center.dy, greaterThan(0.5));
    for (final print in backs) {
      expect(print.turns.abs(), greaterThan(0));
      expect(print.center.dx - print.width / 2, greaterThanOrEqualTo(0));
      expect(print.center.dx + print.width / 2, lessThanOrEqualTo(1));
      expect(print.center.dy - print.height / 2, greaterThanOrEqualTo(0));
      expect(print.center.dy + print.height / 2, lessThanOrEqualTo(1));
    }
    // 按住：主图向下滑出（横向位置与尺寸不变），背后的照片整摞向上
    // 抽出并摆正。
    expect(cover.pressedCenter.dy, greaterThan(cover.center.dy + 0.02));
    expect(cover.pressedCenter.dx, cover.center.dx);
    expect(cover.pressedWidth, cover.width);
    expect(cover.pressedHeight, cover.height);
    // 下移后仍留在卡片里，底边不会跑出图片区。
    expect(
      cover.pressedCenter.dy + cover.pressedHeight / 2,
      lessThanOrEqualTo(1),
    );
    for (final print in backs) {
      expect(print.pressedCenter.dy, lessThan(print.center.dy));
      expect(print.pressedTurns, 0);
      // 抽出后仍留在卡片里，最上层不会跑到卡片外面
      expect(print.pressedCenter.dy - print.pressedHeight / 2, greaterThan(0));
    }
    // 每层只比下一层高一点，形成一摞竖向文件
    final ordered = <AlbumCardPrint>[...backs]
      ..sort((a, b) => a.photoIndex.compareTo(b.photoIndex));
    for (var index = 1; index < ordered.length; index++) {
      expect(ordered[index].center.dy, lessThan(ordered[index - 1].center.dy));
    }
  });

  test('黑胶与邮票使用专属相框', () {
    final vinyl = albumCardPrints(
      AlbumCardStyle.vinyl,
      backPhotoCount: 8,
      seed: 1,
    );
    expect(vinyl.last.isCover, isTrue);
    expect(vinyl.last.vinyl, isTrue);
    expect(vinyl.where((print) => print.vinyl), hasLength(1));

    final stamp = albumCardPrints(
      AlbumCardStyle.stamp,
      backPhotoCount: 8,
      seed: 1,
    );
    expect(stamp.last.isCover, isTrue);
    expect(stamp.every((print) => print.stamp), isTrue);
  });

  test('相册 key 的种子稳定，不同 key 得到不同种子', () {
    expect(albumCardSeed('__favorites__'), albumCardSeed('__favorites__'));
    expect(albumCardSeed('__favorites__'), isNot(albumCardSeed('__unfiled__')));
  });
}
