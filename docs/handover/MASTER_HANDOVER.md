# ملف استلام Smart Meters

تاريخ الاستلام: 2026-12-16. الملف الكامل للمنتجين معًا موجود في مستودع
`Alikarim4r/daily-checklists-flutter`، المجلد `docs/handover/`، الفرع
`handover/consolidation-20261216`. هذا الملف يلخص ما يخص Smart Meters.

## النسخة المرجعية

الفرع `handover/consolidation-20261216` (`264d801`) = `d4156f2`
(`release/zero-state-v1` مع تقوية الخادم وتخزين الشعار، كان commit محليًا على الماك فقط)
مع كل العمل غير المحفوظ من الماك بتاريخ 2026-12-16 (تغيير الأيقونات، تجميع الرسوم،
نموذج القراءة والاشتراك، الاختبارات، سكربت بناء الويب، ومستندات `docs/canonical`).

فروع الحفظ: `handover/mac-wip-20261216` و`handover/zero-state-v1-local-20261006`.

## أدلة الاختبار

| الجزء | analyze | الاختبارات |
|---|---|---|
| `packages/smart_meters_core` | No issues found | 450 ناجح |
| `apps/dashboard_app` | No issues found | 80 ناجح |
| `apps/admin_app` | No issues found | 34 ناجح |
| `apps/entry_app` | No issues found | 20 ناجح |

- `scripts/check_zero_state_release.py`: PASS (1.0.0+11، صفر بيانات تشغيلية مزروعة).
- `scripts/tests/test_contabo_migration_manifest.py`: 24 ناجح.

## العوائق

- **P0:** مشروع Supabase الإنتاجي `iqcxgtpcfhoapnklxdyl` لا يُحل في DNS، فالموقع
  `meters.alielhassan.com` بلا خادم خلفي يعمل، والبيانات التاريخية غير متحقق منها.
  يحتاج Ali لفحص لوحة Supabase (موقوف أم محذوف) وتحديد وجود نسخة احتياطية.
- **P1:** قرار الترحيل إلى Supabase الذاتي على Contabo (موجود وفارغ)، ووصول Google Play.
- **P2:** المستودع غير منسق بـ `dart format` (233 ملفًا ستتغير).

## قواعد

لا نشر على الإنتاج، ولا دمج في `main`، ولا حذف، ولا ترحيل بيانات دون موافقة Ali.
