# Local changes to flutter_adb 1.0.0

This is a modified copy of flutter_adb 1.0.0 by Pepe Tiebosch (byme.dev), BSD-3-Clause (see LICENSE). Changes:

- adb_crypto.dart: AUTH tokens signed with raw RSA over the PKCS#1 block, as adb does.
- adb_stream.dart: writes wait for the peer's OKAY on a completer instead of polling every 100 ms.
- adb_protocol.dart: protocol 0x01000001 with 1 MB packets; a checksum of 0 is accepted.
- adb_connection.dart: stream ids never repeat; incoming data is parsed without copying the buffer.
- adb_connection.dart: `onAwaitingApproval` fires when the public key is sent, i.e. when the device starts showing
  "Allow USB debugging?", so an app can tell the user to press Allow at that moment (tvhome-setup).
- src/mdns_service_discovery.dart: no `reusePort` on Android, where Dart refuses it and the mDNS socket never opened
  (tvhome-setup's Android app).
- adb_connection.dart: the socket connect waits 5 s, not 1 s (a phone on Wi-Fi was often refused on the first try);
  `--dart-define=ADB_TRACE=true` prints one line per ADB message in and out (never payloads), off by default.
- adb_connection.dart: `askApproval: false` never sends the public key, so a device that doesn't trust it shows no
  "Allow USB debugging?"; the connection ends and `needsApproval` says why (tvhome-setup looks for a saved TV this way).
- `lib/adb_connection.dart`: a failed connection prints the kind of error only, not the address it was to (Android puts prints in the system log).
