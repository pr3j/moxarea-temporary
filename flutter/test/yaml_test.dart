import 'package:flutter_test/flutter_test.dart';
import 'package:moxarea/yaml.dart';

void main() {
  test('yamlEncode writes readable block yaml and quotes dangerous scalars', () {
    final y = yamlEncode({
      'project': {'archive_no': '1405-77', 'branch': 'شعبه ۳', 'empty': '', 'n': 3},
      'notices': [
        {'kind': 'expedite', 'urgent': 1},
        {'kind': 'reminder'},
      ],
      'items': <Object>[],
      'notes': ['a: b', 'plain'],
    });
    expect(y.contains('archive_no: 1405-77'), isTrue, reason: y);
    expect(y.contains('branch: شعبه ۳'), isTrue, reason: y);
    expect(y.contains('empty: ""'), isTrue, reason: y);
    expect(y.contains('- kind: expedite'), isTrue, reason: y);
    expect(y.contains('items: []'), isTrue, reason: y);
    expect(y.contains('"a: b"'), isTrue, reason: y);
    expect(y.endsWith('\n'), isTrue);
  });

  test('yamlSlug is filesystem safe', () {
    expect(yamlSlug('1405-77', 'x'), '1405-77');
    expect(yamlSlug('شعبه ۳ تهران', 'x'), 'شعبه-۳-تهران');
    expect(yamlSlug('a/b\\c', 'x'), 'a-b-c');
    expect(yamlSlug('', 'fallback-id'), 'fallback-id');
  });

  test('projectDocs emits one per-live-project doc (empty sections included)', () {
    final docs = projectDocs({
      'cases': [
        {'id': 'c1', 'archive_no': '1405-1', 'deleted': 0},
        {'id': 'c2', 'archive_no': '1405-2', 'deleted': 0},
        {'id': 'c3', 'archive_no': '1405-3', 'deleted': 1},
      ],
      'notices': [
        {'case_id': 'c1', 'kind': 'expedite'},
        {'case_id': 'c2', 'kind': 'reminder', 'deleted': 1},
      ],
    });
    expect(docs.length, 2);
    expect(docs.first.$1, 'c1');
    expect(docs.first.$2, 'projects/1405-1/project.yaml');
    expect(docs.first.$3.contains('notices: []'), isFalse);
    expect(docs.last.$3.contains('notices: []'), isTrue, reason: docs.last.$3);
  });
}
