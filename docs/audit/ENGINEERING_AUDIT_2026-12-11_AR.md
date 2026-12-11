# تقرير الفحص الهندسي الشامل — Value Attendance / VALUNIVO

**التاريخ:** 2026-12-11 · **الفرع:** `claude/practical-dirac-w3r0p1` · **الـ commit:** `5c3f1a7`
**الوضع:** قراءة فقط. ما اتعدّلش أي كود في التطبيق، وما اتحدّثتش أي مكتبة، وما حصلش أي نشر.

---

## الجزء الأول: تقرير تثبيت الـ Skills

### ملخص القرار

| # | المستودع | الرخصة | آخر تحديث | الحالة | السبب |
|---|---|---|---|---|---|
| 1 | [JeremyMorgan/code-review-skills](https://github.com/JeremyMorgan/code-review-skills) | CC0-1.0 | 2026-06-03 | ✅ **اتثبّت** (plugin رسمي، scope = project) | 22 skill نصّية من غير أي scripts. بتغطي SOLID وجودة الكود والأمان والصلاحيات وقاعدة البيانات |
| 2 | [andrew/managing-dependencies](https://github.com/andrew/managing-dependencies) | CC0-1.0 | 2026-03-08 | ✅ **اتثبّت** (plugin رسمي، scope = project) | فحص سلسلة التوريد وتقييم المكتبات. نصّي من غير scripts |
| 3 | [milad-ahmd/agent-skills](https://github.com/milad-ahmd/agent-skills) | MIT | 2026-12-11 (نشط جدًا) | ✅ **اتثبّت جزئيًا** (6 من 95) | اتختار: `dependency-doctor` و`dead-code-funeral` و`architecture-doctor` و`api-auth-auditor` و`gh-actions-auditor` و`test-gap-hunter`. الـ scripts بتاعتهم Python، وراجعتها: بتشغّل `git` للقراية بس، ومفيهاش حذف ولا شبكة (ما عدا `--resolve` في gh-actions-auditor، وما استخدمتهوش). الـ 89 الباقيين (تسويق، سوشيال ميديا، CV…) ملهمش علاقة بالمشروع |
| 4 | [builtbyish/ai-code-review-skills](https://github.com/builtbyish/ai-code-review-skills) | MIT | 2026-07-26 (commit واحد) | ✅ **اتثبّت جزئيًا** (1 من 15) | `database-data-integrity` بس، عشان يغطّي فحص قاعدة البيانات. الباقي بيكرر اللي في (1) و(3) |
| 5 | [aaron484/code-architecture-auditor](https://github.com/aaron484/code-architecture-auditor) | **PolyForm Noncommercial** | 2026-06-15 | ❌ **مرفوض** | الرخصة بتمنع الاستخدام التجاري، والمشروع ده نظام شركة تجارية. ووظيفته مغطّاة بـ `architecture-doctor` |
| 6 | [r00tbear/project-context-skill](https://github.com/r00tbear/project-context-skill) | MIT | 2026-09-23 | ❌ **مرفوض (مش متوافق)** | الـ SKILL.md بيقول إن **jCodeMunch MCP إجباري** ("jCodeMunch is REQUIRED")، وده مش موجود في البيئة. كمان بيكتب ملفات `repodocs/` ويعدّل `CLAUDE.md`، وده عكس شرط القراءة فقط |
| 7 | [ezzatmakar/ai-code-skills](https://github.com/ezzatmakar/ai-code-skills) | MIT | 2026-12-03 | ❌ **مرفوض** | الـ skills متفصّلة على Laravel وNext.js (`laravel-pr-review` و`nextjs-pr-review` و`next-js-clean-code`…)، والمشروع Node بدون framework + Flutter. فيه كمان `install.sh` بيعدّل إعدادات عامة |
| 8 | [kimsanbaev-karim/architect-review](https://github.com/kimsanbaev-karim/architect-review) | MIT | 2026-04-12 | ❌ **مرفوض** | بيشغّل 17 agent بالتوازي (تكلفة عالية)، وجزء من معاييره خاص بالألعاب (gamedev)، وبيكتب في فولدر `.review/` جوه المشروع. بيكرر `architecture-doctor` |
| 9 | [Consensys/repo-security-review](https://github.com/Consensys/repo-security-review) | **مفيش ملف رخصة** | 2026-12-09 | ❌ **مرفوض** | من غير رخصة يبقى قانونيًا "كل الحقوق محفوظة". كمان `scripts/setup.sh` بيثبّت أدوات نظام (gitleaks وsemgrep وgrype…) |
| 10 | [amragl/codebase-review](https://github.com/amragl/codebase-review) | MIT | 2026-03-21 | ❌ **مرفوض (تكرار)** | بيكرر (1) و(3)، ومصمّم إنه يعمل refactor ويعدّل الكود، وده ممنوع في المهمة دي |

**طريقة التثبيت:**
- (1) و(2) اتثبّتوا بالطريقة الرسمية: `claude plugin marketplace add … --scope project` ثم `claude plugin install … --scope project`. التسجيل اتكتب في ملف جديد هو `.claude/settings.json`.
- (3) و(4) اتنسخوا زي ما هم من غير أي تعديل في `.claude/skills/<name>/`، ومعاهم ملف الرخصة (`LICENSE-milad-ahmd-MIT` و`LICENSE-builtbyish-MIT`). نفس اللي بيعمله `install.sh` بتاعهم مع `SKILLS_DIR=.claude/skills`.
- ما اتعدّلش أي ملف موجود. الإضافات كلها جديدة تحت `.claude/`، ولسه **ما اتعملهاش commit**.

### المهارات المتداخلة

| القدرة | الـ skills اللي بتغطيها | المستخدم فعليًا |
|---|---|---|
| المعمارية | architecture-doctor، initial-software-design-analysis، solid-principles (ومن المرفوضين: aaron484 وkimsanbaev) | architecture-doctor (script) + المراجعة اليدوية |
| الكود الميت | dead-code-funeral، code-duplication-detection | dead-code-funeral + تحقق يدوي بـ `git grep` |
| المكتبات | dependency-doctor، managing-dependencies | الاتنين، مع `npm audit` و`npm outdated` |
| الصلاحيات والـ API | api-auth-auditor، authorization-implementation، authentication-flow-review | api-auth-auditor (معرفش يقرا الـ router المخصص، فاتعمل الفحص بسكربت مخصص + قراءة يدوية) |

---

## الجزء التاني: الفحص الهندسي

### 1. الملخص التنفيذي

المشروع **أعلى من المتوسط بوضوح** من ناحية الهندسة:
- **1050 اختبار تكامل** على PostgreSQL حقيقية: **1047 نجحوا، 0 فشلوا، 3 اتعمل لهم skip**. ده اتشغّل فعلًا على PostgreSQL 16 مؤقتة.
- الـ `typecheck` بتاع TypeScript نجح من غير أخطاء.
- `npm audit`: **صفر ثغرات** في 86 package.
- الـ API فيه 564 route، وكلها بتتحقق من الهوية ما عدا `/healthz` و`/readyz` و`/auth/login` و`/auth/forgot`، ودول عامّين عن قصد.
- مفيش SQL injection: لقيت 182 تعبير `${}` جوه الـ SQL، واحد بس منهم بيتأثر بمدخلات المستخدم وهو محمي بـ whitelist.
- الـ GitHub Actions مثبّتة على commit SHA.

**أهم المخاطر** معماري وأداء، مش أمان:

| الأولوية | الملاحظة |
|---|---|
| 🟠 متوسطة | دورة imports بين 12 ملف في المديولات المالية والمبيعات |
| 🟠 متوسطة | ملفات عملاقة (God files)، سواء في الـ API أو في Flutter |
| 🟠 متوسطة | Foreign keys من غير index على مسارات استعلام مستخدمة فعلًا |
| 🟠 متوسطة | تعارض في سياسة تشغيل الـ migrations بين `vercel.json` و`db-migrate.yml` |
| 🟡 منخفضة | باجين صغيرين بيرجّعوا 500 بدل 400 |

### 2. فحص المعمارية

| # | الملاحظة | الدليل | الخطورة | الثقة |
|---|---|---|---|---|
| A1 | **دورة imports بين 12 ملف**: `brokerage.ts ↔ cash.ts ↔ company-payouts.ts ↔ leads.ts ↔ exclusive.ts ↔ partners.ts …`، ولمسها 127 commit | `architecture-doctor`: "F1 12 files". المسار `api/src/modules/` | متوسطة: أي تعديل في الكاش ممكن يكسر المبيعات، والـ ESM بيحمّلهم بترتيب حساس | عالية |
| A2 | دورة تانية: `auth/context.ts ↔ auth/partner.ts`، بس الـ import فيها lazy (`await import`) فخطرها قليل | `context.ts:112` | منخفضة | عالية |
| A3 | **ملفات عملاقة في الـ API**: `exclusive.ts` (1968 سطر)، `cash.ts` (1475 سطر، وبيستوردها 12 ملف)، `leads.ts` (1368 سطر، 14 ملف)، `integrations.ts` (1151)، و`tracking.ts` (بيستورد 25 ملف) | تقرير architecture-doctor | متوسطة: صعبة في المراجعة، وكل تعديل بيلمس ملف كبير | عالية |
| A4 | **ملفات عملاقة في Flutter**: `app/lib/jph/services/api_service.dart` (1871 سطر، 82 commit، وهو أكتر ملف بيتعدّل في المشروع). الصفحات من 1600 لـ 2200 سطر (`exclusive_projects_page.dart` و`advance_summary.dart` و`leave_summary.dart` و`projects_hub.dart`). كمان `ui_en.dart` فيه 4923 سطر | تقرير architecture-doctor | متوسطة | عالية |
| A5 | **أكتر من مكان لنشر الـ API**: Vercel (الإنتاج حسب `app.yml:57`)، وكمان Netlify (`api/netlify.toml` و`api/netlify/functions/api.ts`) وCloudflare proxy. ده بيزوّد عدد الأماكن اللي محتاجة صيانة | `.github/workflows/app.yml:57`، `api/netlify.toml` | منخفضة–متوسطة | متوسطة (لازم المالك يأكد إن Netlify اتلغى) |
| A6 | إيجابي: الـ router مستقل عن طريقة التشغيل (`handle()` بيخدم Node وserverless)، والأخطاء موحّدة في `errors.ts`، ومفيش framework تقيل | `api/src/http/router.ts:91` | — | — |

**ملاحظة على حدود الأداة:** الـ `architecture-doctor` ما بيقراش imports الـ Dart، فبيكتب "imported by 0" لكل ملفات Flutter. الأرقام اللي فوق لملفات Flutter هي الحجم وعدد الـ commits بس.

### 3. جودة الكود وClean Code

- الكود مكتوب بعناية، وفيه تعليقات بتشرح **ليه** اتعمل كده (أرقام migrations وأكواد أمان زي VA-08 وSEC-06). ده مستوى كويس.
- **فيه عدم اتساق في التحقق من مفاتيح القواميس:** `leads.ts:371` بيستخدم `Object.hasOwn(TABS, …)`، لكن `leads.ts:388` بيستخدم `ORDER[sortKey] ?? …` من غير تحقق (التفاصيل في B1).
- **SQL مكتوب كـ string داخل TypeScript** (زي `settledFromSql` في `context.ts`). ده بيشتغل وكله parameterized، بس بيصعّب إعادة الاستخدام والاختبار. البديل (query builder زي Kysely) **مش موصى بيه دلوقتي**: هيكلّف migration كبيرة جدًا على 300 ملف، والاختبارات الحالية بتغطي السلوك.

### 4. الباجات والأخطاء المنطقية

| # | الباج | الملف:السطر | الدليل | الخطورة | الثقة |
|---|---|---|---|---|---|
| B1 | `GET /leads?sort=constructor` (أو `toString` أو `__proto__`…) بيرجّع **500**. السبب إن `ORDER['constructor']` بيرجّع دالة `Object`، فيتكتب `ORDER BY function Object() {...}` جوه الـ SQL ويحصل syntax error. **مش injection**، لأن النص ثابت ومش في إيد المهاجم | `api/src/modules/leads.ts:388` | اتأكدت منطقيًا بـ Node: `({created:'a'})['constructor'] ?? 'x'` بترجّع `function Object()`. ما اتجربش على الـ API نفسه | منخفضة | عالية |
| B2 | مسار فيه `%` مكسور (زي `/employees/%E0%A4%A`) بيرجّع **500** بدل 400. السبب إن `decodeURIComponent` بيرمي `URIError`، و`fromDbError` بترجّع null | `api/src/http/router.ts:47` | قراءة الكود: `handle()` بيلقط الخطأ ويحوّله لـ `internal_error` | منخفضة (log مزعج + كود حالة غلط) | عالية |
| B3 | لو الـ method غلط بيرجّع **404** ومعاه رسالة "Method not allowed"، والمفروض يرجّع 405 | `router.ts:54` | قراءة الكود | منخفضة جدًا | عالية |
| B4 | `pg.types.setTypeParser(1700/20 → Number)`: كل `numeric` و`bigint` بيتحوّل لـ JS Number. الفلوس بقرشين عشريين آمنة لحد ~90 تريليون، لكن أي `numeric` بدقة أعلى أو أي `bigint` أكبر من 2^53 هيتقرّب بصمت | `api/src/db.ts:4-5` | التعليق نفسه بيقول "small money values"، و`wallet-money.ts:20` بيحوّل لقروش | منخفضة حاليًا (قرار تصميم واعي)، بس يستاهل يتوثّق كقيد | عالية |

### 5. فحص المكتبات (Dependency Audit)

**API (`api/package.json`):**

| المكتبة | المثبّت | الأحدث | الحالة | التوصية |
|---|---|---|---|---|
| pg | ^8.13 | — | مستخدمة، مفيهاش ثغرات | تفضل زي ما هي |
| nodemailer | 10.6.1 | 10.6.6 | patch متأخر | تحديث patch آمن (مستني موافقتك) |
| sanitize-html | 2.18.2 (مثبّتة بالظبط) | — | مستخدمة | التثبيت بالظبط مقصود ومفيش مشكلة |
| tsx | ^4.19 في **dependencies** | — | الإنتاج على Vercel بيتبني bundle بـ esbuild (`scripts/vercel-build.mjs`)، فـ tsx محتاجينه بس لـ `npm start` على سيرفر عادي | منخفضة: تفضل زي ما هي لو التشغيل على سيرفر لسه مطلوب |
| esbuild | `>=0.25.0` | — | **نطاق مفتوح من فوق**: أي `npm install` جديد ممكن يجيب إصدار major فيه breaking changes | تحويله لـ `^0.25.x` أو للإصدار المقفول فعلًا |
| typescript | ^7.0.2 | — | الـ typecheck نجح | — |
| @types/node | 26.6.11 | 26.6.12 | patch | — |

- `npm audit`: **0 ثغرات** (اتشغّل فعلًا).
- `dependency-doctor`: مفيش مكتبات مش مستخدمة ولا imports ناقصة من `package.json`.
- مفيش بدائل أفضل تستاهل الاستبدال. المشروع معتمد عن قصد على عدد قليل جدًا من المكتبات (4 runtime)، وده قرار ممتاز.

**Flutter (`app/pubspec.yaml`, 40 مكتبة):** **ما اتفحصش** بأدوات، لأن Flutter SDK مش موجود في البيئة. ملاحظات من القراءة:
- `file_saver: 0.2.14` مثبّتة بالظبط من غير تعليق يشرح السبب.
- `flutter_secure_storage` واقفة عند 10.x عن قصد (التعليق: 11.x محتاجة compileSdk 37).
- `analysis_options.yaml` بيكتم `deprecated_member_use` كله، وده بيخبّي أي APIs هتتشال في إصدارات Flutter الجاية.

### 6. الكود الميت (اتحقق منه يدويًا)

**مؤكد إنه مش مستخدم** (`git grep -w` على `api/` و`app/` و`.github/`، ومش ظاهر غير في مكان تعريفه):

| العنصر | الملف |
|---|---|
| `companyForPayment`، `tellCompany` | `api/src/modules/company-payouts.ts` |
| `commissionsFor` | `api/src/modules/commissions.ts` |
| `forgetWalletInstalled` | `api/src/modules/wallet.ts` |
| `resetProjectFormsInstalled`، `resetProjectFormKinds` | `api/src/modules/project-forms.ts` |
| `secretsKeyConfigured` | `api/src/lib/secretbox.ts` |
| `FIELD_KEYS` | `api/src/lib/project-form-fields.ts` |
| `EXIT_RING_KEY` | `api/src/lib/office-wifi.ts` |

- **مستخدمين جوه نفس الملف بس، فالـ `export` بتاعهم مش ضروري:** `empHas` و`NOT_ADS` و`INSIGHTS_FIELDS` و`LIST_SELECT`.
- **محتاج تأكيد من المالك:** `api/netlify/functions/api.ts` و`api/netlify.toml`. لو Netlify اتلغى، يتشالوا.
- **إنذارات كاذبة من الأداة، ومستخدمين فعلًا:** `app/web_editor/*.js` و`app/web_push/*.js` و`app/web_loader/va-loader.js` (بتتنسخ في `app.yml`)، و`api/scripts/backup-restore.mjs` و`tools/backup-decrypt.mjs` (عليهم اختبارات)، و`api/vercel/entry.ts` (ده نقطة دخول الإنتاج).

### 7. الأداء

| # | الملاحظة | الدليل | الخطورة | الثقة |
|---|---|---|---|---|
| P1 | **Foreign keys من غير index على مسارات استعلام فعلية:** `tasks(lead_id)` (`leads.ts:644`، في الـ UPDATE وقت دمج الـ leads)، `request_actions(request_id)` (subquery مرتبط في `requests.ts:61,67` بيتنفّذ لكل طلب)، `leads(campaign_id)` و`leads(project_id)` و`leads(partner_company_id)`، `lead_campaigns(project_id)`، `kpi_results(kpi_id)`، `payroll_batch_lines(employee_id)`، `salary_adjustments(employee_id)`، `attendance_corrections(employee_id)` | استعلام على `pg_constraint` و`pg_index` بعد تشغيل كل الـ 109 migration على قاعدة نضيفة. لقيت ~200 FK من غير index، أغلبها أعمدة تدقيق `*_by` ودي مش مهمة | متوسطة، وبتزيد مع حجم البيانات | عالية إن الـ index ناقص. التأثير الفعلي محتاج `EXPLAIN ANALYZE` على بيانات الإنتاج، وما اتعملش |
| P2 | الـ leads بتتعرض بـ `OFFSET` لحد الصفحة 10000 × 200 | `leads.ts:378-391` | منخفضة (keyset pagination أحسن لو الجدول كبر) | عالية |
| P3 | الـ router بيدوّر بالترتيب على 564 route في كل طلب | `router.ts:39` | منخفضة جدًا (ميكروثواني) | عالية |
| P4 | ملف `api_service.dart` واحد لكل نداءات الـ API، وده بيكبّر زمن الـ compile والـ rebuild | A4 | منخفضة | متوسطة |

### 8. الأمان

| # | الملاحظة | الدليل | الخطورة | الثقة |
|---|---|---|---|---|
| S1 | **إيجابي:** 564 route محمية، وحسابات شركات التسويق مقصورة على بيانات شركتها (`partners.ts:793`: `WHERE id=$1 AND company_id=$2`)، وفيه حد للمحاولات على OTP (`auth.ts` حوالي سطر 284) وheaders أمان قوية (`router.ts:94`) | فحص مخصص للـ routes + قراءة يدوية للـ 31 route اللي الأداة علّمت عليها، وطلعوا كلهم محميين بـ wrappers زي `admin()` و`partner()` و`manager()` | — | عالية |
| S2 | على **الويب**، توكن الجلسة متخزّن نص عادي في `localStorage` (`SharedPreferences`)، والجلسة مدتها **180 يوم** وبتتجدد مع الاستخدام. أي XSS = سرقة جلسة طويلة. **مخفّف بقوة** بـ CSP صارم (`script-src 'self'`، من غير `unsafe-inline`) | `app/lib/core/token_store.dart:41`، `api/src/auth/context.ts` (`SESSION_TTL_HOURS`)، `app/deploy/hostinger/.htaccess:54` | منخفضة–متوسطة | عالية |
| S3 | **GitHub Actions:** صلاحيات `contents: write` على مستوى الـ workflow كله (`app.yml:15`، `flag-font.yml:6`، `forms-font.yml:6`، `forms-sample.yml:9`)، و`pages`/`id-token` في `preview.yml:10`. كمان `persist-credentials` مفعّل في `api-ci.yml:23,45` | `gh-actions-auditor` | منخفضة–متوسطة | عالية |
| S4 | 3 اختبارات "least privilege" اتعمل لها **skip** لأن الـ restricted role مش موجود في قاعدة الاختبار، فاختبار إن مستخدم التشغيل ما يقدرش يغيّر الـ schema **ما اتنفّذش** | نتيجة الاختبارات: 456 و457 و903 | متوسطة (الحماية موجودة على الورق بس ما اتجربتش في الـ CI) | عالية |

**ملاحظة:** الـ `gh-actions-auditor` طلّع finding "HIGH" في `.claude/skills/gh-actions-auditor/scripts/fixtures/…`. ده **ملف اختبار تابع للـ skill نفسها**، مش جزء من المشروع، فتجاهلته.

### 9. قاعدة البيانات والـ API

| # | الملاحظة | الدليل | الخطورة | الثقة |
|---|---|---|---|---|
| D1 | **تعارض في سياسة الـ migrations:** `api/vercel.json` → `buildCommand: "node scripts/migrate-if-production.mjs && …"` بيشغّل الـ migrations في build الإنتاج على main، بينما `db-migrate.yml:3` بيقول إنها "never at Vercel build time with the runtime role". لو الـ runtime role معندوش CREATE، أي migration جديدة إما هتفشّل الـ build أو هتعدّي حسب منطق `migrate-if-production`. مصدرين متناقضين لنفس القاعدة | `api/vercel.json`، `.github/workflows/db-migrate.yml:3`، `api/scripts/migrate-if-production.mjs:19-24` | متوسطة | متوسطة (محتاج تأكيد إعدادات Vercel الفعلية) |
| D2 | 109 migration مطبّقين، وفيه نسخ في `db/proposed/` بأرقام متكررة (066 و083…88) مع ملفات rollback. ده كويس، بس ممكن يلخبط حد جديد على المشروع | `db/proposed/` | منخفضة | عالية |
| D3 | 138 جدول، و191 `CREATE INDEX`، و371 علاقة FK، والقيود (CHECK والـ triggers) بتتحوّل لرسايل مفهومة في `fromDbError` | `errors.ts:27` | إيجابي | — |

### 10. الاختبارات والتغطية

- **API:** 1050 اختبار (1047 نجح، 0 فشل، 3 skip) في 122 ثانية. اتشغّل فعلًا.
- **Flutter:** 42 ملف اختبار + اختبار Windows. **ما اتشغّلش** لأن Flutter SDK مش موجود.
- `test-gap-hunter` (تخمين حسب أسماء الملفات بس، ثقة منخفضة): ملفات كتير التعديل ومفيش ملف اختبار باسمها، زي `app.ts` و`org.ts` و`auth/context.ts` و`payroll-calc.ts` و`attendance-calc.ts`. ممكن جدًا تكون متغطية بشكل غير مباشر من اختبارات التكامل. **مفيش تقرير coverage** (`--experimental-test-coverage` مش مفعّل)، فمفيش رقم تغطية حقيقي.

### 11. الدين التقني

1. ملفات عملاقة ودورة imports في المديولات المالية (A1 وA3 وA4).
2. أكتر من مكان نشر (A5).
3. كتم `deprecated_member_use` في Flutter.
4. 9 exports ميتة.
5. نطاق esbuild المفتوح.
6. مفيش قياس coverage.

### 12. خطة التحسين بالأولوية (مستنية موافقتك، وما اتنفّذش منها حاجة)

| الترتيب | الإجراء | الجهد | المخاطرة |
|---|---|---|---|
| 1 | إضافة indexes لـ FKs المسار الساخن (P1). يتعمل في migration جديدة بـ `CREATE INDEX CONCURRENTLY` بعد `EXPLAIN` على الإنتاج | صغير | منخفضة |
| 2 | إصلاح B1 (`Object.hasOwn` في `leads.ts:388`) وB2 (`try/catch` حوالين `decodeURIComponent` يرجّع 400) | صغير جدًا | منخفضة جدًا |
| 3 | حسم سياسة الـ migrations (D1): إما شيلها من `vercel.json` أو تعديل التعليق | صغير | متوسطة (لازم قرارك) |
| 4 | تقليل صلاحيات الـ workflows وإضافة `persist-credentials: false` (S3) | صغير | منخفضة |
| 5 | تشغيل الـ restricted role في الـ CI عشان الـ 3 اختبارات المتعمل لها skip تشتغل (S4) | متوسط | منخفضة |
| 6 | حذف الـ exports الميتة الـ 9، وحذف ملفات Netlify بعد تأكيدك | صغير | منخفضة |
| 7 | تقليل مدة جلسة الويب أو تحويلها لـ cookie `HttpOnly` (S2) | متوسط–كبير | متوسطة (تغيير في المصادقة) |
| 8 | كسر دورة الـ imports بفصل الأنواع والدوال المشتركة في `modules/shared/finance-core.ts`، وتقسيم `api_service.dart` حسب المجال | كبير | متوسطة (تتعمل تدريجيًا، والاختبارات الحالية بتحميها) |
| 9 | تثبيت نطاق esbuild، وتحديث nodemailer لآخر patch | صغير جدًا | منخفضة جدًا |

### 13. التغطية والمناطق اللي ما اتفحصتش

| اتعمل فعلًا | ما اتعملش |
|---|---|
| typecheck ✅، اختبارات API كاملة ✅، `npm audit` و`npm outdated` ✅، تشغيل كل الـ migrations على قاعدة نضيفة ✅، فحص FKs ✅، 6 scripts من الـ skills ✅، مراجعة يدوية للـ router والمصادقة والـ SQL و31 route ✅ | `flutter analyze` و`flutter test` (مفيش SDK)، فحص مكتبات Dart، `EXPLAIN` على بيانات الإنتاج، فحص الـ Android/Windows native، فحص أسرار تاريخ git بأداة متخصصة، مراجعة كل سطر في الـ 98 ألف سطر Dart، اختبار اختراق حي |

> **ملاحظة:** ما اتعملش أي تعديل في الكود ولا في المكتبات ولا في الإنتاج. الإضافات الوحيدة هي `.claude/settings.json` و`.claude/skills/` (الـ skills المثبّتة) والتقرير ده، **وكلهم لسه من غير commit**.
