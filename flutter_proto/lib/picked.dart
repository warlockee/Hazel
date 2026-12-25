import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// 和 ValueListenableBuilder 一样，但只有 pick 挑出来的那几样真变了才重画。
/// 播放器每 0.1 秒报一次位置，而重画一次，整个屏幕都要重新合成一遍：
/// 进度条没挪动一个像素、字幕还是同一句的时候不画，手机少发烫。
class Picked<T, K> extends StatefulWidget {
  const Picked({super.key, required this.of, required this.pick, required this.builder});
  final ValueListenable<T> of;
  final K Function(T value) pick;
  final Widget Function(BuildContext context, T value) builder;
  @override
  State<Picked<T, K>> createState() => _PickedState<T, K>();
}

class _PickedState<T, K> extends State<Picked<T, K>> {
  late K shown;

  void _on() {
    if (widget.pick(widget.of.value) != shown) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.of.addListener(_on);
  }

  @override
  void didUpdateWidget(Picked<T, K> old) {
    super.didUpdateWidget(old);
    if (old.of == widget.of) return;
    old.of.removeListener(_on);
    widget.of.addListener(_on);
  }

  @override
  void dispose() {
    widget.of.removeListener(_on);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.of.value;
    shown = widget.pick(v);
    return widget.builder(context, v);
  }
}
