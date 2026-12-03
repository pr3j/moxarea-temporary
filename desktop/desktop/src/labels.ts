export const noticeKinds: Record<string, string> = {
  reminder: "استحضاری",
  expedite: "تسریع انجام کارشناسی",
  assignment: "ابلاغ کارشناسی",
  supplementary: "نظریه تکمیلی",
  other: "سایر",
};
export const actionKinds: Record<string, string> = {
  registry: "بررسی پرونده ثبتی",
  inquiry: "استعلام",
  visit: "بازدید",
  opinion: "نظریه",
  other: "سایر",
};
export const feeStatuses: Record<string, string> = {
  unpaid: "پرداخت‌نشده",
  partial: "بخشی پرداخت شده",
  paid: "پرداخت شده",
};
export const paymentDestinations: Record<string, string> = {
  kanoon: "کانون کارشناسان",
  markaz: "مرکز کارشناسان",
};
export const expertTypes: Record<string, string> = {
  single: "انفرادی",
  panel: "هیأتی",
};

/** Kinds a user-made template can be attached to (متن آماده برای هر کار). */
export const templateKinds: Record<string, string> = {
  duty: "تکلیف کارشناس",
  description: "توضیحات پرونده",
  notice: "متن اخطار / ابلاغ",
  action: "یادداشت اقدام",
  result: "نتیجه اقدام",
  opinion: "نظریه",
  other: "سایر",
};
