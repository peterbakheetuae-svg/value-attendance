# تغييرات قاعدة البيانات

> **ما اتشغّلتش أي migration على الإنتاج.** كل اللي تحت اتعمل على قاعدة PostgreSQL 16 محلية مؤقتة.

## 1. Migration جديدة: `121_fk_lookup_indexes.sql` (finding P1)

**نوعها:** إضافة بس. مفيش تغيير في أي جدول أو عمود أو صف أو constraint. كل جملة فيها `CREATE INDEX IF NOT EXISTS`، فتشغيلها أكتر من مرة آمن.

| Index | الاستعلام اللي بيخدمه (من `api/src`) | قبل | بعد | الحجم | وقت البناء |
|---|---|---|---|---|---|
| `request_actions_request ON request_actions (request_id)` | subquery «اتوافق بواسطة» في قائمة الطلبات (بيتنفّذ لكل صف) + `loadActions()` | 409 ms (صفحة 50) / 9.6 ms | **10.5 ms / 0.06 ms** | 3.2 MB | 61 ms |
| `tasks_lead ON tasks (lead_id) WHERE lead_id IS NOT NULL` | دمج lead مكرر (`UPDATE tasks … WHERE lead_id`) + فحص الـ FK عند حذف lead | 2.9 ms | **0.26 ms** | 632 kB | 10 ms |
| `leads_duplicate_of ON leads (duplicate_of) WHERE … IS NOT NULL` | فحص الـ FK الذاتي مع كل حذف lead (كان بيعمل scan على كل الـ leads) | 41.7 ms | **2.7 ms** | 32 kB | 22 ms |
| `leads_campaign ON leads (campaign_id) WHERE … IS NOT NULL` | leads الحملة أو شركة التسويق + فحص التكرار في Meta sync | 19.6 ms | **0.03 ms** | 1.2 MB | 62 ms |

- **بيانات القياس:** 200 ألف lead، و30 ألف task، و60 ألف request، و150 ألف request_action، و300 موظف، و400 حملة. القياس اتعمل بـ `EXPLAIN (ANALYZE, BUFFERS)`، وأخدنا المتوسط بعد ما الـ cache سخن.
- **مرشحين اترفضوا** (مفيش استعلام ساخن بيستخدمهم، والـ index هيبقى تكلفة كتابة من غير فايدة): `leads(project_id)` و`leads(partner_company_id)` و`employees(team_id)` و`employees(sales_manager_id)`. وكمان حوالي 200 FK من نوع `*_by` (أعمدة تدقيق محدش بيدوّر بيها).
- **القفل:** الـ runner بيشغّل كل migration جوه transaction عليها advisory lock، فـ `CREATE INDEX CONCURRENTLY` مش ممكن. `CREATE INDEX` العادي بيقفل **الكتابة** على الجدول وقت البناء بس. بالأحجام اللي فوق، ده أقل من ثانية. لو جدول `leads` في الإنتاج أكبر بكتير، شغّلها في وقت هادي.
- **الرجوع:** `DROP INDEX IF EXISTS request_actions_request, tasks_lead, leads_duplicate_of, leads_campaign;`. ممكن في أي وقت، ومفيش حاجة معتمدة عليهم.
- **التحقق:**
  - `fk-lookup-indexes-121.test.ts` بيتأكد من التعريفات، وإن الـ planner بيستخدم كل index، وإن الملف مفيهوش غير indexes إضافية.
  - `release-migrations.test.ts` اتشغّل كمان.
  - تطبيق فعلي على القاعدة الكبيرة طلّع `applied: 121_fk_lookup_indexes.sql`، والتشغيل التاني طلّع `already up to date`.

## 2. سياسة الـ migrations: مسار واحد بس (finding D1)

| قبل | بعد |
|---|---|
| build الإنتاج على Vercel (`vercel.json`) وNetlify كان بيشغّل `scripts/migrate-if-production.mjs` بالـ `DATABASE_URL` بتاع التشغيل | الـ build بيبني بس. **مفيش build ولا start ولا install بيلمس الـ schema** |
| `db-migrate.yml` كان بيقول العكس | `db-migrate.yml` بقى المسار **الوحيد**: workflow_dispatch، من main بس، environment `production-db` (عليه reviewers)، secret `MIGRATION_DATABASE_URL`، فحص `EXPECT_DATABASE`، `contents: read` |
| الـ runtime role لازم يكون معاه CREATE عشان الـ build يعدّي | الـ runtime role ممكن (ولازم) يبقى بالصلاحيات الأقل |

`api/test/migrate-guard.test.ts` بيمنع إن الوضع ده يرجع تاني.

## ⚠️ مطلوب من المالك (قبل release فيها migration)

1. **أنشئ الـ secret** `MIGRATION_DATABASE_URL` في GitHub → Settings → Environments → `production-db`. ده connection string لـ role بيملك الـ schema، مش الـ role بتاع التشغيل.
2. بعد الـ merge، شغّل **Actions → db-migrate → Run workflow** من main، واكتب اسم القاعدة في `expect_database`. ده هيطبّق 121، وهي الـ migration الوحيدة المستنية.
3. بعد ما تتأكد إن (2) اشتغل: نزّل صلاحيات `DATABASE_URL` بتاع Vercel لـ runtime role من غير CREATE/ALTER. التطبيق مبقاش محتاجها.
4. لحد (1) و(2)، **الـ API الجديد شغّال عادي من غير 121**. الـ indexes دي للسرعة بس، والكود مش معتمد عليها.
