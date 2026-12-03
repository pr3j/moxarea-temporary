import 'package:flutter_test/flutter_test.dart';
import 'package:moxarea/auth.dart';

void main() {
  test('normalizeSecret folds Arabic/Persian letters, digits and spacing', () {
    expect(normalizeSecret('question', '  كيوان  '), 'کیوان');
    expect(normalizeSecret('question', 'مدرسه\u200cی\u200cاول'), 'مدرسه ی اول');
    expect(normalizeSecret('question', '۱۲۳'), '123');
    expect(normalizeSecret('question', 'ABC'), 'abc');
    expect(normalizeSecret('password', '  Ki  '), '  Ki  ');
  });

  test('checkSecret enforces the per-kind minimums', () {
    expect(checkSecret('password', 'short'), 'PASSPHRASE_TOO_SHORT');
    expect(checkSecret('password', 'long enough'), isNull);
    expect(checkSecret('pin', '123'), 'PIN_TOO_SHORT');
    expect(checkSecret('pin', '1234'), isNull);
    expect(checkSecret('pattern', '0,1,2'), 'PATTERN_TOO_SHORT');
    expect(checkSecret('pattern', '0,1,2,3'), isNull);
    expect(checkSecret('question', 'a'), 'ANSWER_TOO_SHORT');
    expect(checkSecret('question', 'ok'), isNull);
    expect(checkSecret('biometric', ''), isNull);
  });

  test('patternDots counts visited cells', () {
    expect(patternDots(''), 0);
    expect(patternDots('0,1,2'), 3);
    expect(patternDots('0,1,2,3,4'), 5);
  });

  test('a method verifies its own secret and rejects a wrong one', () async {
    final pw = await AuthMethod.create(
      id: 'a', kind: 'password', label: '', question: '', secret: 'correct horse');
    expect(await pw.verify('correct horse'), isTrue);
    expect(await pw.verify('wrong horse'), isFalse);

    final pin = await AuthMethod.create(
      id: 'b', kind: 'pin', label: '', question: '', secret: '1234');
    expect(await pin.verify('1234'), isTrue);
    expect(await pin.verify('4321'), isFalse);

    final pat = await AuthMethod.create(
      id: 'c', kind: 'pattern', label: '', question: '', secret: '0,1,2,3');
    expect(await pat.verify('0,1,2,3'), isTrue);
    expect(await pat.verify('0,1,2,4'), isFalse);
  });

  test('a question answer matches despite keyboard variants', () async {
    final q = await AuthMethod.create(
      id: 'd', kind: 'question', label: '', question: 'نام؟', secret: 'كيوان');
    expect(await q.verify('کیوان'), isTrue);
    expect(await q.verify('  کیوان  '), isTrue);
    expect(await q.verify('کيوان'), isTrue);
    expect(await q.verify('کیوان۲'), isFalse);
  });

  test('biometric methods need no verifier and reject plain verification', () async {
    final b = await AuthMethod.create(
      id: 'e', kind: 'biometric', label: '', question: '', secret: '');
    expect(b.saltHex.isEmpty, isTrue);
    expect(await b.verify('anything'), isFalse);
  });

  test('methods survive a JSON roundtrip', () async {
    final m = await AuthMethod.create(
      id: 'f', kind: 'pin', label: 'کارت', question: '', secret: '9876');
    final back = AuthMethod.fromJson(m.toJson());
    expect(back.id, 'f');
    expect(back.kind, 'pin');
    expect(back.label, 'کارت');
    expect(await back.verify('9876'), isTrue);
    expect(await back.verify('1111'), isFalse);
  });
}
