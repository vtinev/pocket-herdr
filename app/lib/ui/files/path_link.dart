/// Whether inline code in a chat reads as a file path worth a tap: `/etc/hosts`,
/// `~/notes.md`, `lib/main.dart`, `README.md`; not a command, call or URL.
bool looksLikePath(String s) {
  if (s.isEmpty || s.length > 300 || s.contains(RegExp(r'\s'))) return false;
  if (s.contains('://') || s.contains(RegExp(r'[()=;|&<>$`"*,]'))) return false;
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
