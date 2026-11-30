import 'dart:typed_data';

import '../native/reticulum_node.dart';
import 'announce_node.dart';

/// The identity held by librmobl_reticulum, kept until the process ends.
class NativeAnnounceNode implements AnnounceNode {
  const NativeAnnounceNode();

  ReticulumNode get _node => ReticulumNode.instance;

  @override
  Uint8List ensureDestination() {
    if (_node.destination == null) _node.start();
    return _node.destination!;
  }

  @override
  Uint8List announce(DateTime time) => _node.announce(time);

  @override
  Uint8List? readAnnounce(Uint8List packet) => _node.readAnnounce(packet);
}
