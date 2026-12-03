import 'i18n.dart';

// Getters (not consts) so the labels follow the language chosen in Settings.
Map<String, String> get noticeKinds => {
      'reminder': tr('استحضاری'),
      'expedite': tr('تسریع انجام کارشناسی'),
      'assignment': tr('ابلاغ کارشناسی'),
      'supplementary': tr('نظریه تکمیلی'),
      'other': tr('سایر'),
    };

Map<String, String> get actionKinds => {
      'registry': tr('بررسی پرونده ثبتی'),
      'inquiry': tr('استعلام'),
      'visit': tr('بازدید'),
      'opinion': tr('نظریه'),
      'other': tr('سایر'),
    };

Map<String, String> get feeStatuses => {
      'unpaid': tr('پرداخت‌نشده'),
      'partial': tr('بخشی پرداخت شده'),
      'paid': tr('پرداخت شده'),
    };

Map<String, String> get paymentDestinations => {
      'kanoon': tr('کانون کارشناسان'),
      'markaz': tr('مرکز کارشناسان'),
    };

Map<String, String> get expertTypes => {
      'single': tr('انفرادی'),
      'panel': tr('هیأتی'),
    };

/// Kinds a user-made template can be attached to (متن آماده برای هر کار).
Map<String, String> get templateKinds => {
      'duty': tr('تکلیف کارشناس'),
      'description': tr('توضیحات پرونده'),
      'notice': tr('متن اخطار / ابلاغ'),
      'action': tr('یادداشت اقدام'),
      'result': tr('نتیجه اقدام'),
      'opinion': tr('نظریه'),
      'other': tr('سایر'),
    };
