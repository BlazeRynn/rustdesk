import 'package:flutter_hbb/common/widgets/autocomplete.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_test/flutter_test.dart';

Peer _peer({
  required String id,
  String alias = '',
  String username = '',
  String hostname = '',
  bool online = false,
}) {
  final peer = Peer(
    id: id,
    username: username,
    hostname: hostname,
    alias: alias,
    platform: '',
    rdpPort: '',
    rdpUsername: '',
  );
  peer.online = online;
  return peer;
}

void main() {
  test('autocomplete merges recent and discovered endpoints', () {
    final peers = mergePeers(
      recentPeers: [_peer(id: '192.168.1.24')],
      lanPeers: [_peer(id: '192.168.1.24', alias: 'Office PC', username: 'lan-user', online: true)],
    );

    expect(peers, hasLength(1));
    expect(peers.single.id, '192.168.1.24');
    expect(peers.single.alias, 'Office PC');
    expect(peers.single.username, 'lan-user');
    expect(peers.single.online, isTrue);
  });

  test('one tile per address with local names, favorites and live discovery',
      () {
    final home = _peer(id: '192.168.1.2', alias: 'Office');
    final peers = mergePeers(
      recentPeers: [home],
      favoritePeers: [home, _peer(id: 'desk.example.org')],
      lanPeers: [
        _peer(id: home.id, hostname: 'DESKTOP', online: true),
        _peer(id: '${home.id}:22000'),
      ],
    );
    expect(peers.map((p) => p.id),
        [home.id, 'desk.example.org', '${home.id}:22000']);
    expect(peers.first.alias, 'Office');
    expect(peers.first.hostname, 'DESKTOP');
    expect(peers.first.online, isTrue);
    expect(home.online, isFalse);
  });

  test('online callback updates currently displayed options', () async {
    final loader = AllPeersLoader(
      queryOnlines: (ids) async {},
      queryOnlineDebounce: Duration(milliseconds: 1),
    );
    final displayedOptions = [_peer(id: '123456789')];

    loader.queryOnlines(displayedOptions);
    loader.updateOnlineStateForTesting({
      'onlines': '123456789',
      'offlines': '',
    });

    expect(displayedOptions.single.online, isTrue);
    await Future.delayed(Duration(milliseconds: 2));
  });
}
