/// Whether inline code in a chat reads as a file path worth a tap: `/etc/hosts`,
/// `~/notes.md`, `lib/main.dart`, `README.md`; not a command, call or URL.
bool looksLikePath(String s) {
  if (s.isEmpty || s.length > 300 || s.contains(RegExp(r'[\t\n\r]'))) {
    return false;
  }
  if (s.contains('://') || s.contains(RegExp(r'[()=;|&<>$`"*,]'))) return false;
  if (s.contains(' ')) {
    // A file name with spaces (`/w/My notes.md`): absolute, ending in an extension,
    // no word a flag. shortcut: `/usr/bin/python3 run.py` still passes; opening it
    // then says it is not found.
    return (s.startsWith('/') || s.startsWith('~/')) &&
        RegExp(r'\.[A-Za-z][A-Za-z0-9]{0,7}$').hasMatch(s) &&
        !s.split(' ').any((w) => w.startsWith('-'));
  }
  if (s.startsWith('/') ||
      s.startsWith('~/') ||
      s.startsWith('./') ||
      s.startsWith('../')) {
    return true;
  }
  // A name with an extension of letters (not `v1.2` or `Phase.working`).
  final ext = RegExp(r'\.([A-Za-z][A-Za-z0-9]{0,7})$').firstMatch(s);
  if (ext == null) return false;
  if (s.contains('/')) return true;
  return _knownExts.contains(ext.group(1)!.toLowerCase());
}

const _knownExts = {
  'md',
  'txt',
  'json',
  'yaml',
  'yml',
  'toml',
  'lock',
  'rs',
  'dart',
  'py',
  'js', //
  'ts', 'tsx', 'jsx', 'go', 'kt', 'java', 'swift', 'c', 'h', 'cpp', 'sh', 'zsh',
  'html', 'css', 'scss', 'sql', 'xml', 'gradle', 'kts', 'png', 'jpg', 'jpeg',
  'gif', 'webp', 'svg', 'pdf', 'log', 'csv', 'env', 'ini', 'cfg', 'conf',
};

/// The machine path a markdown link points to: a `file://` URL, decoded, or a bare
/// path; null for a web link.
String? linkedPath(String href) {
  if (href.startsWith('file://')) {
    try {
      final p = Uri.parse(href).toFilePath(windows: false);
      return p.isEmpty ? null : p;
    } on FormatException {
      return null;
    } on UnsupportedError {
      return null; // a file URL with a host
    }
  }
  if (href.contains(':')) return null;
  try {
    final p = Uri.decodeFull(href);
    return looksLikePath(p) ? p : null;
  } on ArgumentError {
    return null;
  }
}

/// [path] as an absolute (or `~/`) path, relative ones against [cwd].
String resolvePath(String path, String cwd) {
  if (path.startsWith('/') || path.startsWith('~/')) return path;
  final parts = cwd.split('/').where((p) => p.isNotEmpty).toList();
  for (final p in path.split('/')) {
    if (p.isEmpty || p == '.') continue;
    if (p == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(p);
    }
  }
  return '/${parts.join('/')}';
}
