import 'dart:math' as math;

import 'api.dart';

/// 首页信息流的播放顺序。
///
/// shown = shown[0..cur]（放过的和当前这部，位置永远不动）+ 待播队列 + rest。
/// 人随时可能正划到一半，后一部已经露出来了，所以后面的片也不能自己换位置：
/// - 补一页、片库有新片：只往末尾加
/// - 往回划：划过去的那几部放回 rest 最前面，再往下划还是它们，顺序不变
/// - 只有人自己动了队列、点了一部片，后面才重排
class FeedOrder {
  List<Film> shown = const [];
  int cur = 0;

  /// 当前这部后面、不在队列里的，按顺序
  final rest = <Film>[];

  Film? get current => cur < shown.length ? shown[cur] : null;

  void start(List<Film> items) {
    shown = [items.first];
    cur = 0;
    rest
      ..clear()
      ..addAll(items.skip(1));
  }

  /// 划到了第 i 格
  void moveTo(int i) {
    if (i < cur) {
      final back = shown.sublist(i + 1, math.min(cur + 1, shown.length));
      final ids = {for (final f in back) f.id};
      rest
        ..removeWhere((f) => ids.contains(f.id))
        ..insertAll(0, back);
    } else {
      final ids = {for (final f in shown.sublist(cur, math.min(i + 1, shown.length))) f.id};
      rest.removeWhere((f) => ids.contains(f.id));
    }
    cur = i;
  }

  /// 队列变了：重排当前这部后面的。列表真变了才返回 true
  bool recompose(List<Film> queue) {
    final head = shown.sublist(0, math.min(cur + 1, shown.length));
    final seen = <int>{if (head.isNotEmpty) head.last.id};
    return _set([
      ...head,
      for (final f in [...queue, ...rest])
        if (seen.add(f.id)) f,
    ]);
  }

  /// 又拿到一批片：没有的接在最后，返回加了几部
  int append(Iterable<Film> films) {
    final have = {for (final f in [...shown, ...rest]) f.id};
    final fresh = [for (final f in films) if (have.add(f.id)) f];
    rest.addAll(fresh);
    if (fresh.isNotEmpty) shown = [...shown, ...fresh];
    return fresh.length;
  }

  /// 片库里删掉的片：从当前这部后面拿走（队列里的留着，由队列自己管）
  bool prune(Set<int> ids, List<Film> queue) {
    rest.removeWhere((f) => !ids.contains(f.id));
    final keep = {...ids, for (final f in queue) f.id};
    return _set([for (var i = 0; i < shown.length; i++) if (i <= cur || keep.contains(shown[i].id)) shown[i]]);
  }

  void shuffleRest(math.Random r) => rest.shuffle(r);

  bool _set(List<Film> out) {
    if (out.length == shown.length && [for (var i = 0; i < out.length; i++) out[i].id == shown[i].id].every((x) => x)) return false;
    shown = out;
    return true;
  }
}
