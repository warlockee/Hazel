import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/profile.dart';

void main() {
  test('远程访问状态归类', () {
    expect(RemoteStatusCard.kind({'enabled': false}), 'off');
    expect(RemoteStatusCard.kind({'enabled': true, 'online': false, 'nat': 'easy'}), 'offline');
    expect(RemoteStatusCard.kind({'enabled': true, 'online': true, 'nat': 'easy'}), 'ready');
    expect(RemoteStatusCard.kind({'enabled': true, 'online': true, 'nat': 'unknown'}), 'ready');
    expect(RemoteStatusCard.kind({'enabled': true, 'online': true, 'nat': 'hard'}), 'hard');
    expect(RemoteStatusCard.kind({'enabled': true, 'online': true, 'nat': 'blocked'}), 'noudp');
    // 路由器上开好了入口：路由器换不换端口都不要紧
    expect(RemoteStatusCard.kind({'enabled': true, 'online': true, 'nat': 'hard', 'mapped': true}), 'ready');
  });
}
