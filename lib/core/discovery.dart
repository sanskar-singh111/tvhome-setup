// Finding TVs on the home network, three ways at once:
//  - mDNS for Android 11+ wireless debugging (_adb-tls-connect), which needs a pairing code the first time;
//  - mDNS for the Android TV remote service (_androidtvremote2), which every Android TV and Google TV announces even
//    before debugging is on, so we can name the TV and tell the person to switch debugging on;
//  - a sweep of the home subnet for port 5555, where TVs with "network debugging" listen. Those don't announce
//    themselves at all.
import 'dart:async';
import 'dart:io';

// Our own copy of flutter_adb, so its mDNS helper is ours to use.
// ignore: implementation_imports
import 'package:flutter_adb/src/mdns_service_discovery.dart';

import 'host_services.dart';

enum FoundBy { networkDebugging, wirelessDebugging, remoteService, typed }

class FoundTv {
  const FoundTv({required this.host, required this.port, required this.name, required this.by});
  final String host;
  final int port;
  final String name;
  final FoundBy by;

  /// Debugging is on and we can try to connect. A TV found only by its remote service needs debugging switched on.
  bool get debuggingOn => by != FoundBy.remoteService;

  /// Android 11+ wireless debugging: the TV must be paired with a code before the first connection.
  bool get needsPairing => by == FoundBy.wirelessDebugging;

  String get address => '$host:$port';
}

/// The OS refused local network access, so nothing on the home network can be reached.
class LocalNetworkRefused implements Exception {
  const LocalNetworkRefused();
}

class Discovery {
  Discovery({this.sweepTimeout = const Duration(milliseconds: 350), this.network});
  final Duration sweepTimeout;

  /// Android's permission and multicast lock; null on the desktop, which needs neither.
  final NetworkAccess? network;

  /// Everything found, as it's found. Ends after the sweep and the mDNS lookups are done (about 6 s). Ends with
  /// [LocalNetworkRefused] when the OS doesn't let the app look.
  Stream<FoundTv> scan() {
    final out = StreamController<FoundTv>();
    final seen = <String>{};
    void add(FoundTv t) {
      // One entry per TV: debugging beats the remote service, which only says the TV exists.
      final key = '${t.host}:${t.by == FoundBy.remoteService ? 'r' : t.port}';
      if (seen.add(key) && !out.isClosed) out.add(t);
    }

    () async {
      final net = network;
      if (net != null && !await net.ensureAllowed()) {
        out.addError(const LocalNetworkRefused());
        return;
      }
      await net?.holdMulticast();
      try {
        await Future.wait([
          _sweep(add),
          _mdns('_adb-tls-connect._tcp.local', FoundBy.wirelessDebugging, add),
          _mdns('_androidtvremote2._tcp.local', FoundBy.remoteService, add),
        ]);
      } finally {
        await net?.releaseMulticast();
      }
    }().catchError((Object _) {}).whenComplete(out.close);
    return out.stream;
  }

  Future<void> _mdns(String type, FoundBy by, void Function(FoundTv) add) async {
    final lookup = MulticastDnsRecordLookup();
    try {
      await lookup.start();
      await for (final domain
          in lookup.lookupPtr(type).timeout(const Duration(seconds: 5), onTimeout: (s) => s.close())) {
        final name = domain.endsWith('.$type') ? domain.substring(0, domain.length - type.length - 1) : domain;
        for (final srv in await lookup.lookupSrv(domain)) {
          final addresses = await lookup.lookupAddresses(srv.target);
          final v4 = addresses.where((a) => a.type == InternetAddressType.IPv4).toList();
          if (v4.isEmpty) continue;
          add(FoundTv(host: v4.first.address, port: srv.port, name: _cleanName(name), by: by));
        }
      }
    } catch (_) {
      // No multicast on this network or no permission yet; the sweep still runs.
    } finally {
      await lookup.stop();
    }
  }

  /// "adb-1234ABCD-xYz" is just a serial; anything else is the name the person gave the TV.
  static String _cleanName(String n) => n.startsWith('adb-') ? 'Android TV' : n.replaceAll(r'\032', ' ');

  Future<void> _sweep(void Function(FoundTv) add) async {
    // Never this device itself: a phone with its own debugging on listens on 5555 too.
    final own = {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
        for (final a in i.addresses) a.address,
    };
    final targets = <String>[];
    for (final prefix in await homeSubnets()) {
      for (var i = 1; i < 255; i++) {
        if (!own.contains('$prefix.$i')) targets.add('$prefix.$i');
      }
    }
    // 64 at a time keeps it to about 2 s for a /24 without flooding a small router.
    var next = 0;
    Future<void> worker() async {
      while (next < targets.length) {
        final host = targets[next++];
        if (await _open(host, 5555)) {
          add(FoundTv(host: host, port: 5555, name: 'Android TV', by: FoundBy.networkDebugging));
        }
      }
    }

    await Future.wait(List.generate(64, (_) => worker()));
  }

  Future<bool> _open(String host, int port) async {
    try {
      final s = await Socket.connect(host, port, timeout: sweepTimeout);
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The first three parts of each private IPv4 address this computer has, e.g. "192.168.1".
  static Future<List<String>> homeSubnets() async {
    final out = <String>{};
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        final p = a.address.split('.').map(int.parse).toList();
        final private = p[0] == 10 || (p[0] == 172 && p[1] >= 16 && p[1] <= 31) || (p[0] == 192 && p[1] == 168);
        if (private) out.add('${p[0]}.${p[1]}.${p[2]}');
      }
    }
    return out.toList();
  }

  /// "192.168.1.50", "192.168.1.50:5555" or "192.168.1.50:37123"; null if it isn't an address.
  static FoundTv? parseTyped(String text) {
    final m = RegExp(r'^\s*(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?\s*$').firstMatch(text);
    if (m == null) return null;
    if (m[1]!.split('.').any((p) => int.parse(p) > 255)) return null;
    final port = int.tryParse(m[2] ?? '') ?? 5555;
    if (port < 1 || port > 65535) return null;
    return FoundTv(host: m[1]!, port: port, name: 'Android TV', by: FoundBy.typed);
  }
}
