# تقرير المعالجة — VALUNIVO / Value Attendance

- **التاريخ:** 2026-12-11
- **الفرع:** `claude/practical-dirac-w3r0p1`. ما اتعملش merge على main، وما حصلش أي نشر ولا APK ولا migration على الإنتاج.
- **المرجع:** نتائج [`ENGINEERING_AUDIT_2026-12-11_AR.md`](ENGINEERING_AUDIT_2026-12-11_AR.md) بنفس أكوادها (A/B/P/S/D).
- **سجل التغييرات:** 11 commit صغير، كل واحد فيه موضوع واحد وممكن يتراجع لوحده (`git log 3f3aa05..HEAD`).

كل بند هنا اتعمله اختبار، واتشغّل فعلًا. التفاصيل والأرقام في [`VERIFICATION-REPORT.md`](VERIFICATION-REPORT.md).

---

## تصحيحات على تقرير الفحص الأصلي

| البند | الحالة | التوضيح |
|---|---|---|
| **S4** («3 اختبارات least-privilege متعمل لها skip ومش بتتنفّذ») | **كان غلط** | الـ CI (`api-ci.yml`) بيشغّل الـ suite مرتين، والمرة التانية بـ `TEST_APP_ROLE=1` تحت الـ role المقيّد، فالـ 3 اختبارات دول **بيتنفّذوا** فعلًا. الـ skip في المرة الأولى مقصود. اتأكدت بالتشغيل المحلي في الوضعين. |
| **B2** («% مكسور → 500») | **أخطر من اللي اتكتب** | فيه target زي `GET //x:99999/` من غير تسجيل دخول كان **بيوقّع عملية Node كلها**: `new URL()` بيرمي برا الـ try، والسيرفر بيموت. ده بيأثر على الإنتاج، لأن Vercel بيستخدم `createHandler` (نفس الكود). اتأكدت منه بالتشغيل («SERVER DIED»). |
| **B3** («المفروض 405 مش 404») | **اتسابت 404 عن قصد** | `employees.test.ts` بيثبّت إن `DELETE /employees/:id` يرجّع 404، وأي client ممكن يكون معتمد على كده. تغييرها كسر عقد API، فرجعت 404. المهم إنها مبقتش ترجّع 500 أبدًا. |
| **P1** (FK indexes) | **اتقاس فعلًا** | التقرير الأصلي قال «محتاج EXPLAIN على بيانات حقيقية». اتقاس على 200 ألف lead، و4 بس من المرشّحين كانوا يستاهلوا index. التفاصيل في [`DATABASE-CHANGES.md`](DATABASE-CHANGES.md). |

---

## الأولوية 1: باجات وظيفية

### R1 (B1): `GET /leads?sort=constructor` بيرجّع 500
- **السبب الجذري:** `ORDER[sortKey] ?? ORDER.created`. مفتاح زي `constructor` أو `toString` بيرجّع دالة من `Object.prototype`، ونصها بيتكتب جوه `ORDER BY`، فيطلع SQL syntax error. **مش injection**، لأن النص ثابت ومش في إيد المستخدم.
- **الملفات:** `api/src/modules/leads.ts`
- **الحل:** `Object.hasOwn(ORDER, sortKey)`، وهو نفس النمط المستخدم مع `TABS` في نفس الملف.
- **الاختبارات:** `api/test/input-robustness.test.ts`:
  - كل أسماء `Object.prototype` اتجربت كـ `sort` وكـ `tab`.
  - fuzz على **كل GET route** × قيم عدائية × كل مفتاح query بيقراه الكود.
- **النتيجة:** 200 بالترتيب الافتراضي. نفس الاختبار على الكود القديم طلّع **295 خطأ 500**.

### R2 (B2 + الاكتشاف الجديد): request مشوّه بيوقّع العملية أو بيرجّع 500
- **السبب الجذري:**
  - `new URL(rawUrl, base)` كان برا الـ `try` في `handle()`، فأي target زي `//host:99999/` كان بيرمي exception مش متلقط.
  - `decodeURIComponent` كان بيرمي `URIError` ويتحوّل لـ 500.
- **الملفات:** `api/src/http/router.ts`
- **الحل:**
  - `splitTarget()`: بيقسّم المسار من غير `new URL`، ولازم يبدأ بـ `/`، وإلا يرجّع 400.
  - `decodeSegment()`: بيرجّع 400 «Malformed URL».
  - `createHandler` و`createFetchHandler` اتلفّوا بـ try/catch أخير بيسجّل الخطأ ويرجّع 500 JSON، بدل ما العملية تموت.
- **الاختبارات:** `input-robustness.test.ts`:
  - socket خام بيبعت `//x:99999/` و`//[` و`%E0%A4%A` و`%` و`%zz` وabsolute-form.
  - بعد كل واحد، `/healthz` لازم يفضل يرجّع 200، يعني السيرفر لسه عايش.
  - fuzz على **339 write route** × 6 أشكال body.
- **النتيجة:** 0 أخطاء ≥ 500. الاختبار نفسه **فشل بالكامل على الكود القديم** (5/5)، وده بيثبت إنه بيكشف المشكلة فعلًا.

### R3 (B3): method غلط
- اتعمل 405، وبعدين **رجع 404** عشان نحافظ على عقد الـ API (التفاصيل فوق).
- الاختبار: «known path, wrong method → 404 not_found، مش 500».

---

## الأولوية 2: المعمارية

### R4 (A1): دورة الـ imports في المديولات المالية
- **السبب الجذري:**
  - `cash.ts` كان بيصدّر فحوصات الصلاحيات (`canOffice` و`canHrView` و`canHrOperate` و`hrDesk` و`hrOperators`)، وفي نفس الوقت بيستورد المديولات اللي محتاجاها (brokerage وcompany-payouts وexclusive وexpense-classes وproject-forms).
  - `payouts` و`company-payouts` كانوا بيستوردوا بعض عشان ثابت واحد.
  - في ESM، الملف اللي بيتحمّل الأول بيشوف bindings الملف التاني لسه مش متهيّأة (TDZ).
- **الملفات:**
  - جديد: `api/src/modules/cash-access.ts` و`api/src/modules/payout-otp-ttl.ts`.
  - اتعدّل: `cash.ts` و`brokerage.ts` و`company-payouts.ts` و`exclusive.ts` و`expense-classes.ts` و`project-forms.ts` و`partners.ts` و`campaign-spend.ts` و`payouts.ts`.
- **الحل:**
  - فحوصات الصلاحيات اتنقلت **زي ما هي حرفيًا** لـ `cash-access.ts`، و`cash.ts` بيعيد تصديرها، فمفيش أي import قديم اتكسر.
  - `cash.ts` بقى بيحمّل `brokerage.ts` وقت الحاجة بس، لـ hook عكس الإيصال. ده نفس النمط اللي `leads.ts` بيستخدمه أصلًا مع `leads-import` و`meta_sync`.
- **الاختبارات:** `api/test/module-cycles.test.ts`:
  - بيبني رسم الـ imports الـ static لكل `src/`، ويفشل لو لقى أي دورة.
  - فيه self-check إن الـ detector بيشوف الدورات وبيتجاهل الـ lazy وtype-only imports.
- **النتيجة:**
  - الدورات الـ static: **8 → 0** (madge مع تجاهل الـ async imports).
  - إجمالي الدورات: **14 → 7**، والـ 7 الباقيين كلهم عن طريق `await import()` مقصود جوه دوال.
  - الاختبار على الشجرة القديمة **فشل** وطلّع الدورات بالاسم.

### A3/A4 (ملفات عملاقة: `exclusive.ts` 2042 سطر، `api_service.dart` 1976 سطر)
- **ما اتقسموش في الجولة دي، عن قصد.** دول قلب الفلوس والحجوزات، وتقسيمهم من غير تغطية اختبارات للـ UI (في حالة `api_service.dart`) هيبقى مخاطرة بسلوك شغّال، من غير مكسب وظيفي فوري.
- الخطة المقترحة مكتوبة في [`REMAINING-ISSUES.md`](REMAINING-ISSUES.md).

---

## الأولوية 3: قاعدة البيانات

### R5 (P1): FK indexes مختارة من الاستعلامات الفعلية
- **migration جديدة:** `db/migrations/121_fk_lookup_indexes.sql`. فيها 4 indexes كلها `IF NOT EXISTS`، وطريقة الرجوع مكتوبة في الملف نفسه.
- **الاختبار:** `api/test/fk-lookup-indexes-121.test.ts`:
  - التعريفات صح.
  - الـ planner بيستخدم كل index.
  - الملف مفيهوش غير `CREATE INDEX IF NOT EXISTS`.
- **النتيجة:**
  - صفحة الطلبات: **409ms → 10.5ms**.
  - حذف lead: **41.7 → 2.7ms**.
  - باقي الأرقام في [`DATABASE-CHANGES.md`](DATABASE-CHANGES.md).
- **ما اتطبّقش على الإنتاج.**

### R6 (D1): تعارض vercel.json مع db-migrate.yml
- **السبب الجذري:** build الإنتاج على Vercel وNetlify كان بيشغّل `migrate-if-production.mjs` بالـ `DATABASE_URL` بتاع التشغيل. في نفس الوقت، `db-migrate.yml` بيقول إن ده ممنوع. يعني فيه مصدرين متناقضين، وده بيجبر الـ runtime role يكون معاه صلاحية تغيير الـ schema.
- **الملفات:**
  - `vercel.json` و`api/vercel.json` و`api/netlify.toml` و`api/package.json` (`start:prod`).
  - اتمسح `api/scripts/migrate-if-production.mjs`.
  - `api/test/migrate-guard.test.ts` و`api/test/security-rules-unit.test.ts` و`docs/INTEGRATION.md`.
- **الحل:** مسار واحد بس للـ migrations، وهو `db-migrate.yml`:
  - بيتشغّل يدوي، ومن main بس.
  - في environment اسمه `production-db` عليه reviewers.
  - بـ credential خاص بيه (`MIGRATION_DATABASE_URL`).
  - فيه `EXPECT_DATABASE`.
- **الاختبار:** `migrate-guard.test.ts` (4 اختبارات):
  - مفيش build ولا start ولا install بيشغّل migration أو seed.
  - شروط `db-migrate.yml` موجودة.
  - مفيش workflow تاني بيعمل migrate.
  - الـ runner محتفظ بالـ advisory lock وإعادة الفحص.
- ⚠️ **مطلوب من المالك قبل أول release فيها migration:** في [`DATABASE-CHANGES.md`](DATABASE-CHANGES.md).

---

## الأولوية 4: الأمان

### R7 (S3): صلاحيات `GITHUB_TOKEN`
- **الملفات:** `app.yml` و`preview.yml` و`flag-font.yml` و`forms-font.yml` و`forms-sample.yml` و`api-ci.yml`.
- **الحل:**
  - على مستوى الـ workflow: `contents: read`.
  - الـ write بقى للـ job اللي محتاجه بس.
  - `pages`/`id-token` بقوا لـ job الـ deploy بس.
  - `persist-credentials: false` في `api-ci.yml`.
- **النتيجة:** `gh-actions-auditor` بقى بيقول «No findings».

### R8: تشخيصات في نسخة الـ release (لقيته أثناء الشغل)
- **السبب الجذري:** 283 `print()` في 22 ملف بتطبع ردود الـ API وأجسام الطلبات والـ ids في logcat/console، **حتى في نسخة الـ release**.
- **الحل:** `app/lib/core/dev_log.dart`، وهو `devLog()` بيكتب بس لما `kDebugMode`.
- **النتيجة:** `avoid_print` في `lib/` بقى 0.

### S1/S2
- **S1** بند إيجابي، ومفيش حاجة تتعمل.
- **S2** (توكن الويب في `localStorage` + جلسة 180 يوم) **محتاج قرار منتج**، فاتنقل لـ [`REMAINING-ISSUES.md`](REMAINING-ISSUES.md). ما اتعملش أي تغيير يضعف أي حماية موجودة.

---

## الأولوية 5: الكود الميت

### R9 (§6)
- اتشالت الـ 9 exports الميتة، وكل واحدة اتأكدت بـ `git grep -w` على `api/` و`app/` و`.github/`.
- اتشالت imports ومتغيرات محلية مش مستخدمة.
- 4 exports بقت private.
- `noUnusedLocals: true` في `api/tsconfig.json`، عشان أي كود ميت جديد يفشّل الـ typecheck.
- `.gitignore`: اتضاف `__pycache__/` و`*.py[cod]`، والـ `.pyc` اللي كان متتبّع اتشال من الـ tracking.
- **Netlify (A5):** ملفاتها **فضلت** لحد ما المالك يقرر. بس الـ build بتاعها بقى مبيعملش migration (R6).

---

## الأولوية 6: Flutter

### R10: `flutter analyze` من 794 → 30 مشكلة (0 errors قبل وبعد)

| الفئة | قبل | بعد | اللي اتعمل |
|---|---|---|---|
| `use_build_context_synchronously` | 55 | **0** | guard بـ `mounted` (لـ `State.context`) أو `ctx.mounted` (لأي context تاني متخزّن أو context بتاع dialog) بعد كل `await`. الـ return بيحصل جوه الـ try/finally الموجود، فالـ flags زي `_cameraInUse` بتتصفّر برضه. |
| `avoid_print` | 283 | 0 (في lib) | `devLog` (R8) |
| `dead_null_aware_expression` | 201 | 0 | `AppLocalizations.of/get` بترجّع `String` مش nullable، وكل المفاتيح الـ 197 موجودة في `ar.json` و`en.json`. |
| imports/casts/`!`/أسماء locals | 171 | 0 | `dart fix` |
| `unused_element` | 28+2 | 0 | 30 تعريف private ميت اتشال (دوال وكلاسات painter وdialogs قديمة) |
| `unused_local_variable` / `unused_field` (final) | 44 | 16 | الـ locals اللي مفيهاش side effects، والـ final fields اللي محدش بيقراها. الـ 15 field الباقيين في الـ state بيتكتبوا ومحدش بيقراهم، ومتسجلين في REMAINING. |
| `unreachable_switch_default` | 2 | 0 | |
| `deprecated_member_use` (كان **مكتوم** في `analysis_options`) | 722 | 68 | 654 `withOpacity` → `withValues(alpha:)`، في الأماكن اللي الـ analyzer علّم عليها بس. |

- **الاختبارات:** `flutter test`: **289/289** بعد كل مرحلة.
- **نهايات الأسطر:** ملفات الـ CRLF اتحافظ عليها، واتأكدت إن مفيش ملف اتغيّرت نهاياته ولا بقى فيه خليط.

### R11: اكتشاف أثناء الشغل (ما اتصلّحش، **محتاج قرار**)
- `shift_service.dart:286` و`shift_tracker.dart:36` بيقروا `weakFixM` من إعدادات السيرفر، بس **عمرهم ما بيمرّروه** لـ `officeExitEvidence`. يعني حد «القراءة الضعيفة» اللي بيتظبط من السيرفر مش بيتطبّق، وبيتطبّق الافتراضي (200م) دايمًا.
- تصليحه بيغيّر سلوك تنبيه الخروج من المكتب، ودي business logic حساسة، فاتسجّل في REMAINING ومستني قرار.

---

## ما اتغيّرش عن قصد
- **أي dependency.** ده كان ممنوع في التعليمات. التوصيات في [`DEPENDENCY-CHANGES.md`](DEPENDENCY-CHANGES.md).
- **سكربتات النشر على Hostinger وقاعدة «النسخة الحية + اللي قبلها».** متلمستش.
- **عقود الـ API:** 404 للـ method الغلط فضلت زي ما هي، والـ re-exports محافظة على كل أسماء الـ imports.
- **بيانات الإنتاج والـ schema بتاعه.** ما اتلمسوش.
