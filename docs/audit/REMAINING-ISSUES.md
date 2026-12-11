# المشاكل المتبقية

دي بنود اتفحصت فعلًا، لكن ما اتصلّحتش في الجولة دي. السبب واحد من تلاتة: محتاجة **قرار منك**، أو بتغيّر سلوك المستخدم، أو مخاطرتها أكبر من فايدتها دلوقتي من غير اختبارات UI.

## محتاج قرار أو إجراء من المالك

| # | البند | ليه ما اتعملش | المقترح |
|---|---|---|---|
| O1 | **`MIGRATION_DATABASE_URL`** مش متأكد إنه موجود في environment `production-db` | إعداد في GitHub، مش في الكود | قبل أول release فيها migration. migration 121 مستنية (التفاصيل في `DATABASE-CHANGES.md`) |
| O2 | `DATABASE_URL` بتاع Vercel غالبًا لسه role معاه CREATE | إعداد إنتاج | بعد O1، نزّله لـ runtime role. الـ CI بيختبر الـ suite كله تحت `TEST_APP_ROLE=1` |
| O3 | **Netlify (A5):** `api/netlify/**` لسه بتشغّل API حي بالكود القديم (`createFetchHandler`) | لازم تأكيد إن مفيش حاجة بتستخدمه | لو مش مستخدم: يتقفل الـ site ويتمسحوا الملفين. الـ build بتاعه مبقاش بيعمل migrations |
| O4 | **R11: `weakFixM` من السيرفر مش بيتطبّق**: `shift_service.dart:286` و`shift_tracker.dart:36` بيقروه وبيخزّنوه، بس `officeExitEvidence()` معندهاش باراميتر ليه، فالحد الافتراضي (200م) هو اللي بيتطبّق دايمًا | تصليحه بيغيّر متى بيرنّ تنبيه الخروج من المكتب | قرار: إما نوصّله (وده سلوك جديد ومحتاج اختبار ميداني)، أو نشيل الإعداد من السيرفر والكاش |
| O5 | **S2: توكن الويب** في `localStorage`، والجلسة **180 يوم** بتتجدد مع الاستخدام | تقصيرها بيطلّع المستخدمين أكتر. وتحويلها لـ cookie `HttpOnly` محتاج تغيير في الـ API والـ CORS | الحماية الموجودة: CSP صارم `script-src 'self'` من غير `unsafe-inline`. المقترح: جلسة ويب أقصر (مثلًا 30 يوم) مع تجديد صامت، أو cookie `HttpOnly; SameSite=Strict` على نفس الدومين. **ما اتعملش أي تغيير يضعف الحماية الحالية** |
| O6 | تحديثات المكتبات | التعليمات منعت ده | `DEPENDENCY-CHANGES.md` (فيه ترتيب مقترح) |

## معمارية (A3/A4): تقسيم الملفات العملاقة

| الملف | الحجم | الخطة المقترحة (PR لكل خطوة، ومن غير تغيير في الـ routes أو العقود) |
|---|---|---|
| `api/src/modules/exclusive.ts` | 2042 سطر، 46 route | 1. `exclusive-money.ts` (`salesMoneyOverview` والحجوزات والتحصيل) 2. `exclusive-units.ts` (الوحدات والمخزون) 3. الـ routes تفضل في `exclusive.ts` وتنادي عليهم. الاختبارات الموجودة (حجوزات ووحدات وفلوس) هي شبكة الأمان |
| `app/lib/jph/services/api_service.dart` | 1976 سطر | تقسيم حسب الدومين (`ApiService.cash` و`.leads`…) مع الاحتفاظ بـ `ApiService.post/get` كواجهة. **محتاج اختبارات widget/integration الأول**، لأن مفيش تغطية UI للشاشات اللي بتستخدمه |
| صفحات 1600–2200 سطر (`exclusive_projects_page` و`advance_summary` و`leave_summary` و`projects_hub`) | — | استخراج الـ widgets اللي ملهاش state لملفات لوحدها |

**دورات الـ imports الباقية (7):** كلها عن طريق `await import()` جوه دوال (leads → leads-import/meta_sync، وcontext → partner، وcash → brokerage). دي آمنة في الـ ESM، لأن التحميل بيحصل بعد الـ start-up. `module-cycles.test.ts` بيمنع أي دورة static جديدة.

## Flutter: 30 ملاحظة analyzer (0 errors)

| النوع | العدد | السبب |
|---|---|---|
| `unused_field` | 15 | fields في الـ state بتتكتب (`setState`) ومحدش بيقراها، زي `_isRefreshing` و`_loadingFadeAnimation/_loadingScaleAnimation` (لوحتين) و`_fadeAnimation/_scaleAnimation/_isLoading` (splash) و`_attendanceByProject/_todayStats` (بيتملوا من API ومبيتعرضوش). شيلها بيلمس منطق التحميل، والأفضل تتشال مع مراجعة الشاشة. **`_attendanceByProject/_todayStats` معناهم إن فيه طلب API بيحصل على الفاضي في كل تحميل للوحة صاحب الشركة** |
| `unused_local_variable` | 1 | `weakFixM` (O4) |
| `curly_braces_in_flow_control_structures` | 7 | شكلية، و`dart fix` مش بيصلّحها في الحالات دي |
| `unintended_html_in_doc_comment` | 4 | تعليقات توثيق |
| `file_names` | 3 | `Send_Notifications_Page.dart` و`View_Notifications_Page.dart` و`FinancialRequestApi.dart`. تغيير الاسم بيلمس كل الـ imports |

**Deprecated APIs الباقية (68):**
- `value` (28، غالبًا `DropdownButtonFormField.value` → `initialValue`)
- `activeColor` (19)
- `useMaterial3` (4)
- `surfaceVariant` (4)
- `onBackground`/`background` (4)
- `dialogBackgroundColor` (2)
- `desiredAccuracy` (2، geolocator → `LocationSettings`)
- `convertHtml` (2)
- `window` (1)
- `onChanged`/`groupValue` (2، Radio → RadioGroup)

دي تغييرات سلوكية أو شكلية، ومحتاجة تجربة على الشاشة. الكتم في `analysis_options.yaml` لسه موجود.

## أخرى

| البند | الحالة |
|---|---|
| B4: `numeric`/`bigint` → JS Number | قرار تصميم واعي (الفلوس بقرشين عشريين). يتوثّق كقيد |
| P2: `OFFSET` في قائمة الـ leads | منخفض. keyset pagination لو الجدول كبر |
| مفيش قياس coverage | `node --test --experimental-test-coverage` ممكن يتضاف للـ CI |
| اختبار `data-reset` تحت الـ role المقيّد | بيرجّع 409 **عن قصد** (الـ role ممنوع من TRUNCATE)، والـ CI بيعدّيه بـ `--test-skip-pattern`، والسلوك متغطّي في `least-privilege.test.ts`. موجود من قبل المعالجة |
| `flutter build` (web/apk/windows) | ما اتعملش build للنشر هنا. الـ CI (`app.yml`) هو اللي بيبني. `flutter analyze` + `flutter test` اتشغّلوا فعلًا |
