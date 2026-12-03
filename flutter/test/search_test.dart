import 'package:flutter_test/flutter_test.dart';
import 'package:moxarea/db.dart';
import 'package:moxarea/search.dart';

DbRow row(Map<String, Object?> over) => {
      'id': '1',
      'archive_no': '1405-77',
      'branch': 'شعبه ۳',
      'notified_on': '2026-10-01',
      'duty': 'تکلیف',
      'description': 'توضیح',
      'expert_type': 'single',
      'parties': 'احمدی 0912',
      'location': 'تهران',
      'fee_status': 'unpaid',
      'status': 'open',
      'notice_count': 1,
      'urgent_open': 1,
      'overdue_count': 0,
      'due_soon': 1,
      'action_count': 0,
      ...over,
    };

void main() {
  test('tokenising: quotes stick, minus negates, key:value becomes ops', () {
    expect(parseSearch('شعبه:تهران "احمدی 0912" -بازی').text, ['احمدی 0912', '-بازی']);
    final ops = parseSearch('شعبه:تهران').ops;
    expect(ops.length, 1);
    expect(ops.first.key, 'branch');
    expect(parseSearch('-وضعیت:تمام‌شده').ops.first.negate, isTrue);
    expect(parseSearch('فوری').ops.first.key, 'urgent');
  });

  test('free text, negation and quotes', () {
    final r = row({});
    expect(matchCase(r, parseSearch('تهران احمدی')), isTrue);
    expect(matchCase(r, parseSearch('تهران رضا')), isFalse);
    expect(matchCase(r, parseSearch('"احمدی 0912"')), isTrue);
    expect(matchCase(r, parseSearch('تهران -رضا')), isTrue);
    expect(matchCase(r, parseSearch('تهران -احمدی')), isFalse);
  });

  test('field and flag operators', () {
    final r = row({});
    expect(matchCase(r, parseSearch('شعبه:شعبه')), isTrue);
    expect(matchCase(r, parseSearch('شعبه:کرج')), isFalse);
    expect(matchCase(r, parseSearch('وضعیت:باز')), isTrue);
    expect(matchCase(r, parseSearch('وضعیت:تمام‌شده')), isFalse);
    expect(matchCase(r, parseSearch('-وضعیت:تمام‌شده')), isTrue);
    expect(matchCase(r, parseSearch('فوری')), isTrue);
    expect(matchCase(r, parseSearch('فوری:بله')), isTrue);
    expect(matchCase(r, parseSearch('فوری:خیر')), isFalse);
    expect(matchCase(row({'urgent_open': 0}), parseSearch('فوری:خیر')), isTrue);
    expect(matchCase(r, parseSearch('دستمزد:پرداخت‌نشده')), isTrue);
    expect(matchCase(r, parseSearch('دستمزد:paid')), isFalse);
    expect(matchCase(r, parseSearch('اقدام:ندارد')), isTrue);
    expect(matchCase(r, parseSearch('اقدام:دارد')), isFalse);
    expect(matchCase(r, parseSearch('محل:تهران طرف:احمدی')), isTrue);
    expect(matchCase(row({'status': 'done'}), parseSearch('وضعیت:باز')), isFalse);
  });

  test('متن searches the notice and action text', () {
    final r = row({'search_text': 'استعلام از ثبت اسناد — بازدید انجام شد'});
    expect(matchCase(r, parseSearch('متن:استعلام')), isTrue);
    expect(matchCase(r, parseSearch('متن:نقشه')), isFalse);
    expect(matchCase(r, parseSearch('-متن:استعلام')), isFalse);
  });
}
