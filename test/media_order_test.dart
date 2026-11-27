import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/utils/media_order.dart';

MediaItem _item(String id, DateTime createdAt, {int sortIndex = 0}) {
  return MediaItem(
    id: id,
    fileName: '$id.jpg',
    relativePath: 'media/$id.jpg',
    kind: MediaKind.image,
    sizeBytes: 1,
    createdAt: createdAt,
    addedAt: createdAt,
    sortIndex: sortIndex,
  );
}

void main() {
  test('倒序直接复用仓库列表，不额外复制', () {
    final items = <MediaItem>[
      _item('new', DateTime(2024, 5, 2)),
      _item('old', DateTime(2024, 5, 1)),
    ];
    expect(
      identical(mediaInBrowseOrder(items, ascending: false), items),
      isTrue,
    );
  });

  test('正序按天升序，同一天内保持传入的手动位次', () {
    // 仓库给的是「日期倒序 + 同日 sortIndex 升序」。
    final items = <MediaItem>[
      _item('d3-a', DateTime(2024, 5, 3, 10), sortIndex: 0),
      _item('d3-b', DateTime(2024, 5, 3, 9), sortIndex: 1),
      _item('d1-a', DateTime(2024, 5, 1, 10), sortIndex: 0),
      _item('d1-b', DateTime(2024, 5, 1, 9), sortIndex: 1),
    ];

    expect(
      mediaInBrowseOrder(items, ascending: true).map((item) => item.id),
      <String>['d1-a', 'd1-b', 'd3-a', 'd3-b'],
    );
  });
}
