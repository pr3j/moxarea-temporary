import assert from "node:assert/strict";
import { matchCase, parseSearch } from "./search";
import type { CaseRow } from "./types";

const row = (over: Partial<CaseRow>): CaseRow => ({
  id: "1", archive_no: "1405-77", branch: "شعبه ۳", notified_on: "2026-10-01",
  duty: "تکلیف", description: "توضیح", expert_type: "single", expert_names: "[]",
  parties: "احمدی 0912", party_contacts: "[]", phone: null, location: "تهران", fee_status: "unpaid", status: "open",
  branch_of: null, notice_count: 1, urgent_open: 1, overdue_count: 0, due_soon: 1,
  action_count: 0, supplementary_count: 0, payment_count: 0, branch_count: 0,
  ...over,
});

// tokenising: quotes stick together, "-" negates
assert.deepEqual(parseSearch('شعبه:تهران "احمدی 0912" -بازی').text, ["احمدی 0912", "-بازی"]);
assert.deepEqual(parseSearch("شعبه:تهران").ops, [{ key: "branch", value: "تهران", negate: false }]);
assert.deepEqual(parseSearch("-وضعیت:تمام‌شده").ops, [{ key: "status", value: "تمام‌شده", negate: true }]);
assert.deepEqual(parseSearch("فوری").ops, [{ key: "urgent", value: "بله", negate: false }]);

// free text + negation + quotes
const r = row({});
assert.ok(matchCase(r, parseSearch("تهران احمدی")));
assert.ok(!matchCase(r, parseSearch("تهران رضا")));
assert.ok(matchCase(r, parseSearch('"احمدی 0912"')));
assert.ok(matchCase(r, parseSearch("تهران -رضا")));
assert.ok(!matchCase(r, parseSearch("تهران -احمدی")));

// field operators
assert.ok(matchCase(r, parseSearch("شعبه:شعبه")));
assert.ok(!matchCase(r, parseSearch("شعبه:کرج")));
assert.ok(matchCase(r, parseSearch("وضعیت:باز")));
assert.ok(!matchCase(r, parseSearch("وضعیت:تمام‌شده")));
assert.ok(matchCase(r, parseSearch("-وضعیت:تمام‌شده")));
assert.ok(matchCase(r, parseSearch("فوری")));
assert.ok(matchCase(r, parseSearch("فوری:بله")));
assert.ok(!matchCase(r, parseSearch("فوری:خیر")));
assert.ok(matchCase(row({ urgent_open: 0 }), parseSearch("فوری:خیر")));
assert.ok(matchCase(r, parseSearch("دستمزد:پرداخت‌نشده")));
assert.ok(!matchCase(r, parseSearch("دستمزد:paid")));
assert.ok(matchCase(r, parseSearch("اقدام:ندارد")));
assert.ok(!matchCase(r, parseSearch("اقدام:دارد")));
assert.ok(matchCase(r, parseSearch("محل:تهران طرف:احمدی")));
assert.ok(!matchCase(row({ status: "done" }), parseSearch("وضعیت:باز")));

console.log("search: all checks passed");
