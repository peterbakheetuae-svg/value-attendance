# تقرير التحقق

كل الأرقام هنا **من تشغيل فعلي** في جلسة 2026-12-11، ومفيش رقم جاي من قراءة الكود بس. البيئة:
- Node 22، وPostgreSQL 16 محلي مؤقت.
- Flutter 3.38.10 / Dart 3.10.9.
- Chromium عن طريق Playwright المثبّت مسبقًا.

## API: نفس خطوات `api-ci.yml`

| الخطوة (زي الـ CI) | النتيجة |
|---|---|
| `npm audit --omit=dev --audit-level=high` | ✅ 0 ثغرات |
| `npm run typecheck` (ومعاه `noUnusedLocals` الجديد) | ✅ |
| `npm test` (owner/superuser) | ✅ **1062 اختبار: 1059 نجح، 0 فشل، 3 skip** (الـ 3 بيشتغلوا في الوضع التالي) |
| `TEST_APP_ROLE=1` + `--test-skip-pattern="owner only; dry run changes nothing"` (الـ role المقيّد) | ✅ **1061 اختبار: 1059 نجح، 0 فشل، 2 skip** (اختبارين TRUNCATE ممنوعين عن قصد على الـ role ده؛ والـ data-reset متعدّي بالـ pattern زي الـ CI) |
| editor job: `web_editor/test/editor.test.ts` + `host.test.ts` (Chromium + pdftotext) | ✅ **14/14** |

**قبل المعالجة (للمقارنة):** 1050 اختبار، 1047 نجحوا، و3 skip.

**مشاكل ظهرت في التشغيل وإزاي اتحلّت:**
- `employees.test.ts` فشل لأن الـ method الغلط بقى بيرجّع 405. ده كسر عقد → **رجع 404** (commit `1fee5aa`).
- `project-forms-not-installed.test.ts` فشل مرة واحدة بـ `ERR_MODULE_NOT_FOUND`. السبب إني عملت `git stash` مؤقت أثناء ما الـ suite شغّال، فالملفات اختفت لحظة. مش bug. نجح في إعادة التشغيل الكاملة.
- `data-reset` تحت الـ role المقيّد بيرجّع 409. ده **مقصود وموجود من قبل المعالجة** (اتأكدت على commit `3f3aa05` في worktree منفصل)، والـ CI بيعدّيه بنفس الـ skip pattern.

## اختبارات إثبات الإصلاح (لازم تفشل على الكود القديم)

| الاختبار | على الكود القديم | على الكود الجديد |
|---|---|---|
| `input-robustness.test.ts` (targets مشوّهة + fuzz للـ GET) | ❌ 5/5 فشلوا، و**295** خطأ 500، والسيرفر مات على `//x:99999/` | ✅ |
| fuzz لكل write route (339 route × 6 bodies) | — | ✅ 0 ردود ≥ 500 |
| `module-cycles.test.ts` | ❌ طلّع 5 دورات بالاسم (`cash > exclusive > cash`…) | ✅ 0 دورات static |
| `fk-lookup-indexes-121.test.ts` | — (الـ migration جديدة) | ✅ الـ planner بيستخدم الـ 4 indexes |
| `migrate-guard.test.ts` (4 اختبارات) | كان بيختبر السلوك القديم | ✅ مفيش build أو start بيعمل migrate |

**Mutation check:** شلت الحماية مؤقتًا من الكود، ورجّعت الكود القديم، والاختبار فشل في الحالتين. بعد كده رجّعت كل حاجة.

## قياسات قاعدة البيانات
اتعملت على قاعدة فيها 200 ألف lead، بـ `EXPLAIN ANALYZE`. الأرقام في `DATABASE-CHANGES.md`.
- تطبيق 121: `applied`.
- تشغيلها تاني: `already up to date`.

## المعمارية
`madge --circular` (من غير الـ async imports):
- قبل: **8** دورات static.
- بعد: **0**.

## Flutter: اتشغّل فعلًا

| الخطوة | قبل | بعد |
|---|---|---|
| `flutter pub get --enforce-lockfile` | ✅ | ✅ (من غير أي تغيير في `pubspec.lock`) |
| `flutter analyze` (نفس شروط الـ CI: `--no-fatal-infos --no-fatal-warnings`) | 794 ملاحظة، 0 errors | **30 ملاحظة، 0 errors** |
| `flutter analyze` من غير كتم `deprecated_member_use` | 722 deprecated | 68 |
| `flutter test` | 289/289 | **289/289** (اتشغّل بعد كل مرحلة: devLog، وdart fix، وguards الـ context، والكود الميت، وwithValues) |
| نهايات الأسطر | — | مفيش ملف CRLF اتحوّل، ومفيش ملف بقى فيه خليط (اتفحص ملف ملف) |

**ما اتعملش هنا:** `flutter build apk/web/windows`، وتجربة يدوية على جهاز. البناء بيحصل في الـ CI (`app.yml`) عند الـ release. ملفات `windows/flutter/generated_*` اللي `pub get` بيعدّلها اترجعت زي ما كانت، وما اتعملهاش commit.

## مراجعة الـ diff
- كل commit اتراجع قبل ما يتعمل:
  - `git diff` على كل guard اتضاف للـ context، وفيه 3 guards مكررة اتدمجت.
  - إرجاع `null` بدل `return;` في دالة بترجّع `Future<CaptureResult?>`.
  - اتأكدت إن الـ return جوه try/finally عشان `_cameraInUse` يتصفّر.
- حجم الشغل كله: 11 commit، و190 ملف، و+1824 / −2367 سطر. أغلب الحذف كود ميت.
- **ما اتلمسش:** سكربتات Hostinger (`remote-deploy*.sh` و`remote-prune.sh` و`isolation_test.sh`)، والـ lockfiles، والـ schema والبيانات بتاعة الإنتاج.
