/// Tiny block-style YAML writer (no external package). Emits plain scalars where safe
/// and quotes everything else, so the output is human-readable and parseable by any
/// YAML engine. Only the JSON-shaped values we build backups from are supported.

bool _isPlain(String s) {
  if (s.isEmpty) return false;
  final first = s.codeUnitAt(0);
  const badFirst = ' -?:,[]{}&*!|>%@`"\'\'#';
  if (badFirst.contains(String.fromCharCode(first))) return false;
  if (s.endsWith(' ')) return false;
  final lower = s.toLowerCase();
  if (const {'true', 'false', 'null', '~', 'yes', 'no', 'on', 'off'}.contains(lower)) return false;
  if (num.tryParse(s) != null) return false;
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    if (':#,[]{}&*!|>%@`"\'\n\r\t'.contains(c)) return false;
  }
  return true;
}

String _quote(String s) {
  final b = StringBuffer('"');
  for (final r in s.runes) {
    if (r == 0x22) {
      b.write('\\"');
    } else if (r == 0x5C) {
      b.write('\\\\');
    } else if (r == 0x0A) {
      b.write('\\n');
    } else if (r == 0x0D) {
      b.write('\\r');
    } else if (r == 0x09) {
      b.write('\\t');
    } else if (r < 0x20) {
      b.write('\\u${r.toRadixString(16).padLeft(4, '0')}');
    } else {
      b.writeCharCode(r);
    }
  }
  b.write('"');
  return b.toString();
}

String _key(String k) => _isPlain(k) ? k : _quote(k);

String _scalar(Object? v) {
  if (v == null) return 'null';
  if (v is bool) return v ? 'true' : 'false';
  if (v is num) return v.toString();
  if (v is String) return _isPlain(v) ? v : _quote(v);
  return _quote(v.toString());
}

String _pad(int indent) => '  ' * indent;

void _emitMap(Map<Object?, Object?> m, int indent, StringBuffer out) {
  m.forEach((k, v) {
    final key = _key(k.toString());
    if (v is Map && v.isNotEmpty) {
      out.write('${_pad(indent)}$key:\n');
      _emitMap(v, indent + 1, out);
    } else if (v is Map) {
      out.write('${_pad(indent)}$key: {}\n');
    } else if (v is List && v.isNotEmpty) {
      out.write('${_pad(indent)}$key:\n');
      _emitSeq(v, indent, out);
    } else if (v is List) {
      out.write('${_pad(indent)}$key: []\n');
    } else {
      out.write('${_pad(indent)}$key: ${_scalar(v)}\n');
    }
  });
}

void _emitSeq(List<Object?> a, int indent, StringBuffer out) {
  for (final v in a) {
    if (v is Map && v.isNotEmpty) {
      var first = true;
      v.forEach((k, val) {
        final key = _key(k.toString());
        final prefix = first ? '${_pad(indent)}- ' : '${_pad(indent)}  ';
        first = false;
        if (val is Map && val.isNotEmpty) {
          out.write('$prefix$key:\n');
          _emitMap(val, indent + 2, out);
        } else if (val is Map) {
          out.write('$prefix$key: {}\n');
        } else if (val is List && val.isNotEmpty) {
          out.write('$prefix$key:\n');
          _emitSeq(val, indent + 1, out);
        } else if (val is List) {
          out.write('$prefix$key: []\n');
        } else {
          out.write('$prefix$key: ${_scalar(val)}\n');
        }
      });
    } else if (v is Map) {
      out.write('${_pad(indent)}- {}\n');
    } else {
      out.write('${_pad(indent)}- ${_scalar(v)}\n');
    }
  }
}

/// Renders a JSON-shaped value as block-style YAML.
String yamlEncode(Object? value) {
  final out = StringBuffer();
  if (value is Map) {
    _emitMap(value, 0, out);
  } else if (value is List) {
    _emitSeq(value, 0, out);
  } else {
    out.write('${_scalar(value)}\n');
  }
  return out.toString();
}

/// One YAML document per live project: the case row plus its live child rows.
/// Returns `(caseId, relativePath, yaml)` so the same document can be written to the
/// backup ZIP (`projects/<folder>/project.yaml`) and into each project's on-device folder.
/// Empty projects are included, with `[]` sections.
List<(String, String, String)> projectDocs(Map<String, Object?> data) {
  const child = ['notices', 'actions', 'payments', 'notes', 'todos', 'attachments'];
  final docs = <(String, String, String)>[];
  final used = <String>{};
  for (final raw in (data['cases'] as List?) ?? const []) {
    final row = Map<String, Object?>.from(raw as Map);
    if ((row['deleted'] as int? ?? 0) != 0) continue;
    final id = (row['id'] as String?) ?? '';
    var folder = yamlSlug((row['archive_no'] as String?) ?? '', id);
    if (!used.add(folder)) {
      folder = '$folder-${id.length >= 8 ? id.substring(0, 8) : id}';
      used.add(folder);
    }
    final doc = <String, Object?>{'project': row};
    for (final t in child) {
      doc[t] = ((data[t] as List?) ?? const [])
          .map((r) => Map<String, Object?>.from(r as Map))
          .where((m) => (m['case_id'] as String?) == id && (m['deleted'] as int? ?? 0) == 0)
          .toList();
    }
    docs.add((id, 'projects/$folder/project.yaml', yamlEncode(doc)));
  }
  return docs;
}

/// A filesystem/ZIP-safe slug for a project folder name, with a fallback when empty.
String yamlSlug(String raw, String fallback) {
  final s = StringBuffer();
  var lastDash = false;
  for (final r in raw.trim().runes) {
    final c = String.fromCharCode(r);
    final isAlnum = RegExp(r'^[\p{L}\p{N}]$', unicode: true).hasMatch(c) || c == '_';
    if (isAlnum) {
      s.write(c);
      lastDash = false;
    } else if (s.isNotEmpty && !lastDash) {
      s.write('-');
      lastDash = true;
    }
  }
  var out = s.toString().replaceAll(RegExp(r'^-+|-+$'), '');
  if (out.length > 60) out = out.substring(0, 60);
  return out.isEmpty ? fallback : out;
}
