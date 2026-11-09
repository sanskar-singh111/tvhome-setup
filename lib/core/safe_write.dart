// Writing files on the TV so that a reader never finds one empty or half written.
//
// Each file is copied to a temporary name next to it, checked against its MD5, then renamed over the old one: a
// rename either happens or it doesn't, so the old file stays whole until the new one is complete. Everything ends
// with `sync`, because a write that only reached memory is lost if the TV loses power (that emptied 280 theme files
// on the emulator on 7 November, after a hard stop 38 seconds after a copy).
//
// The launcher's provider is the exception. It only takes the real names of theme files and writes them in place,
// so on TVs where the launcher can't read a file the shell copied, the provider writes the file directly. There the
// source is checked first, the old file is kept aside, the result is read back through the provider, and on any
// failure the old file is put back. A provider write that's cut off is put back at the start of the next write.

/// One file to write: [src] on the TV, [name] relative to the folder, [sum] its MD5.
typedef SafeItem = ({String src, String name, String sum});

class SafeWrite {
  static const suffix = '.tvsetup-new';

  /// Where the old file waits during a provider write, and the name it belongs to.
  static const oldDir = '/data/local/tmp/tvsetup-old';

  static final _name = RegExp(r'^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)?$');
  static final _sum = RegExp(r'^[0-9a-f]{32}$');
  static final _path = RegExp(r'^/[A-Za-z0-9_./-]+$');

  /// The shell that writes [items] into [dir]. With [provider], each file goes through the content provider at
  /// [uri] first. Prints "@ok name" or "@bad name" for each file, and ends with sync.
  static String script({
    required String dir,
    required List<SafeItem> items,
    String? uri,
    bool provider = false,
    String old = oldDir,
  }) {
    if (!_path.hasMatch(dir) || !_path.hasMatch(old)) throw ArgumentError('bad folder');
    for (final i in items) {
      if (!_name.hasMatch(i.name) || i.name.contains('..') || !_sum.hasMatch(i.sum) || !_path.hasMatch(i.src)) {
        throw ArgumentError('bad item ${i.name}');
      }
    }
    if (provider && (uri == null || !RegExp(r'^content://[A-Za-z0-9_.]+$').hasMatch(uri))) {
      throw ArgumentError('bad uri');
    }
    final folders = {
      for (final i in items)
        if (i.name.contains('/')) i.name.substring(0, i.name.lastIndexOf('/')),
    };
    final b = StringBuffer()
      ..writeln("D='$dir'; U='${uri ?? ''}'; O='$old'")
      // w <src> <name> <md5>: copy to a temporary name, check, rename over the old file. The old file is untouched
      // until the rename, and a copy that's cut off only ever leaves the temporary file.
      ..writeln('w() {')
      ..writeln('  t="\$D/\$2$suffix"; rm -f "\$t"')
      ..writeln('  if cp "\$1" "\$t" 2>/dev/null; then')
      ..writeln('    case "\$(md5sum "\$t" 2>/dev/null)" in "\$3"*) mv -f "\$t" "\$D/\$2" && return 0 ;; esac')
      ..writeln('  fi')
      ..writeln('  rm -f "\$t"; return 1')
      ..writeln('}')
      ..writeln('mkdir -p "\$D" 2>/dev/null')
      ..writeln('find "\$D" -name "*$suffix" -type f 2>/dev/null | while read f; do rm -f "\$f"; done');
    for (final f in folders) {
      b.writeln('mkdir -p "\$D/$f" 2>/dev/null');
    }
    if (provider) {
      b
        // A provider write that was cut off last time: the old file goes back before anything else.
        ..writeln('if [ -f "\$O/name" ] && [ -f "\$O/file" ]; then')
        ..writeln('  n=\$(cat "\$O/name")')
        ..writeln(
          '  content write --uri "\$U/\$n" < "\$O/file" >/dev/null 2>&1 || { cp "\$O/file" "\$D/\$n.r$suffix" '
          '2>/dev/null && mv -f "\$D/\$n.r$suffix" "\$D/\$n"; }',
        )
        ..writeln('  echo "@recovered \$n"')
        ..writeln('fi')
        ..writeln('rm -rf "\$O"; mkdir -p "\$O"')
        // p <src> <name> <md5>: the provider writes in place, so the source is checked first and the old file is
        // kept until the new one reads back right.
        ..writeln('p() {')
        ..writeln('  case "\$(md5sum "\$1" 2>/dev/null)" in "\$3"*) ;; *) return 1 ;; esac')
        ..writeln('  rm -f "\$O/file" "\$O/name"')
        ..writeln(
          '  if [ -s "\$D/\$2" ]; then cp "\$D/\$2" "\$O/file" && sync && echo "\$2" > "\$O/name" || return 1; fi',
        )
        ..writeln('  rm -f "\$D/\$2"')
        ..writeln('  r=\$(content write --uri "\$U/\$2" < "\$1" 2>&1); s=\$?')
        ..writeln('  if [ \$s = 0 ]; then case "\$r" in *"Unsupported operation"*) s=1 ;; esac; fi')
        ..writeln('  if [ \$s = 0 ]; then')
        ..writeln('    case "\$(content read --uri "\$U/\$2" 2>/dev/null | md5sum)" in "\$3"*) ;; *) s=1 ;; esac')
        ..writeln('  fi')
        // The provider couldn't: the same file by copy and rename. If even that fails, the old file goes back.
        ..writeln('  if [ \$s != 0 ]; then')
        ..writeln('    if w "\$1" "\$2" "\$3"; then s=0')
        ..writeln(
          '    elif [ -f "\$O/file" ]; then cp "\$O/file" "\$D/\$2.r$suffix" && mv -f "\$D/\$2.r$suffix" "\$D/\$2"',
        )
        ..writeln('    fi')
        ..writeln('  fi')
        ..writeln('  rm -f "\$O/file" "\$O/name"')
        ..writeln('  return \$s')
        ..writeln('}');
    }
    final fn = provider ? 'p' : 'w';
    for (final i in items) {
      b.writeln(
        'if $fn \'${i.src}\' \'${i.name}\' ${i.sum}; then echo "@ok ${i.name}"; else echo "@bad ${i.name}"; fi',
      );
    }
    if (provider) b.writeln('rm -rf "\$O"');
    b.writeln('sync; echo "@synced"');
    return b.toString();
  }

  /// The names [script] reported as written, and the ones it didn't write. [synced] is false when the output was cut
  /// off before the end.
  static ({Set<String> ok, Set<String> bad, Set<String> recovered, bool synced}) parse(String out) {
    final ok = <String>{}, bad = <String>{}, recovered = <String>{};
    var synced = false;
    for (final raw in out.split('\n')) {
      final l = raw.trim();
      if (l.startsWith('@ok ')) ok.add(l.substring(4));
      if (l.startsWith('@bad ')) bad.add(l.substring(5));
      if (l.startsWith('@recovered ')) recovered.add(l.substring(11));
      if (l == '@synced') synced = true;
    }
    return (ok: ok, bad: bad, recovered: recovered, synced: synced);
  }
}
