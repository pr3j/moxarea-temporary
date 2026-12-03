import 'db.dart';
import 'util.dart';

/// x.com-style search: free text (all tokens must match) plus `key:value`
/// operators in Persian or English, with `-` negation and "quoted phrases".
/// Mirrors desktop `src/search.ts` - keep the two in step.
class SearchOp {
  final String key;
  final String value;
  final bool negate;
  const SearchOp(this.key, this.value, this.negate);
}

class SearchQuery {
  final List<String> text;
  final List<SearchOp> ops;
  const SearchQuery(this.text, this.ops);
}

const _aliases = {
  'شعبه': 'branch', 'branch': 'branch',
  'وضعیت': 'status', 'status': 'status',
  'فوری': 'urgent', 'urgent': 'urgent',
  'سررسید': 'overdue', 'overdue': 'overdue',
  'دستمزد': 'fee', 'fee': 'fee',
  'اقدام': 'action', 'action': 'action',
  'محل': 'place', 'place': 'place', 'location': 'place',
  'طرف': 'party', 'party': 'party', 'parties': 'party',
  'تکلیف': 'duty', 'duty': 'duty',
  'متن': 'text', 'text': 'text',
};

const _trueValues = {'بله', 'true', '1', 'دارد', 'هست', 'yes'};
const _falseValues = {'خیر', 'false', '0', 'ندارد', 'نیست', 'no'};

const _statusValues = {
  'باز': 'open', 'open': 'open',
  'تمام‌شده': 'done', 'تمام شده': 'done', 'done': 'done', 'تمامشده': 'done',
};

const _feeValues = {
  'پرداخت‌نشده': 'unpaid', 'پرداخت نشده': 'unpaid', 'unpaid': 'unpaid',
  'بخشی': 'partial', 'بخشی پرداخت شده': 'partial', 'partial': 'partial',
  'پرداخت‌شده': 'paid', 'پرداخت شده': 'paid', 'paid': 'paid',
};

SearchQuery parseSearch(String q) {
  final text = <String>[];
  final ops = <SearchOp>[];
  final token = RegExp(r'(-?)"([^"]+)"|(-?)(\S+)');
  for (final m in token.allMatches(q)) {
    final negate = m.group(1) == '-' || m.group(3) == '-';
    final raw = m.group(2) ?? m.group(4) ?? '';
    if (raw.isEmpty) continue;
    final colon = raw.indexOf(':');
    if (colon > 0) {
      final alias = _aliases[raw.substring(0, colon).toLowerCase()];
      var value = raw.substring(colon + 1);
      if (value.startsWith('"') && value.endsWith('"') && value.length > 1) {
        value = value.substring(1, value.length - 1);
      }
      if (alias != null && value.isNotEmpty) {
        ops.add(SearchOp(alias, value, negate));
        continue;
      }
    } else {
      final alias = _aliases[raw.toLowerCase()];
      if (alias == 'urgent' || alias == 'overdue') {
        ops.add(SearchOp(alias!, 'بله', negate));
        continue;
      }
    }
    text.add((negate ? '-' : '') + raw);
  }
  return SearchQuery(text, ops);
}

String _t(Object? v) => toLatinDigits(v is String ? v : v == null ? '' : '$v');

bool _matchOp(DbRow r, SearchOp op) {
  final v = op.value.trim();
  bool hit(bool ok) => op.negate ? !ok : ok;
  int n(String k) => (r[k] as int?) ?? 0;
  switch (op.key) {
    case 'branch':
      return hit(_t(r['branch']).contains(toLatinDigits(v)));
    case 'place':
      return hit(_t(r['location']).contains(toLatinDigits(v)));
    case 'party':
      return hit(_t(r['parties']).contains(toLatinDigits(v)));
    case 'duty':
      return hit(_t(r['duty']).contains(toLatinDigits(v)));
    case 'status':
      final want = _statusValues[toLatinDigits(v).toLowerCase()] ?? _statusValues[v];
      if (want == null) return true;
      return hit(r['status'] == want);
    case 'urgent':
    case 'overdue': {
      final c = op.key == 'urgent' ? n('urgent_open') : n('overdue_count');
      final lv = toLatinDigits(v).toLowerCase();
      if (_trueValues.contains(v) || _trueValues.contains(lv)) return hit(c > 0);
      if (_falseValues.contains(v) || _falseValues.contains(lv)) return hit(c == 0);
      return true;
    }
    case 'fee': {
      final want = _feeValues[toLatinDigits(v).toLowerCase()] ?? _feeValues[v];
      if (want == null) return true;
      return hit(r['fee_status'] == want);
    }
    case 'action': {
      final lv = toLatinDigits(v).toLowerCase();
      if (_trueValues.contains(v) || _trueValues.contains(lv)) return hit(n('action_count') > 0);
      if (_falseValues.contains(v) || _falseValues.contains(lv)) return hit(n('action_count') == 0);
      return true;
    }
    case 'text':
      // notice texts and action notes/results, the operator advertised in the guide
      return hit(_t(r['search_text']).contains(toLatinDigits(v)));
    default:
      return true;
  }
}

/// Every free-text token must appear somewhere; every operator must match.
bool matchCase(DbRow r, SearchQuery q) {
  final blob = _t([
    r['archive_no'], r['branch'], r['duty'], r['description'], r['parties'], r['location']
  ].whereType<String>().join(' '));
  for (var tok in q.text) {
    var negate = false;
    if (tok.startsWith('-')) {
      negate = true;
      tok = tok.substring(1);
    }
    if (tok.isEmpty) continue;
    final found = blob.contains(toLatinDigits(tok));
    if (negate ? found : !found) return false;
  }
  for (final op in q.ops) {
    if (!_matchOp(r, op)) return false;
  }
  return true;
}
