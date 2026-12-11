# تغييرات المكتبات

**مفيش أي مكتبة اتحدّثت أو اتشالت أو اتضافت.** التعليمات منعت ده، والـ lockfiles (`api/package-lock.json` و`app/pubspec.lock`) زي ما هي.
الأداة الوحيدة اللي اتستخدمت من برا المشروع هي `madge@8` عن طريق `npx`، للقياس بس. ما اتضافتش لـ `package.json`.

## API (`api/`)

| الفحص | النتيجة |
|---|---|
| `npm audit` (كل المكتبات) | **0 ثغرات** |
| `npm audit --omit=dev` | **0 ثغرات** |
| `npm outdated` | `nodemailer` 10.6.1 → 10.6.6 (patch)، و`@types/node` 26.6.11 → 26.6.12 (patch) |

**توصيات (مستنية موافقتك):**
1. `nodemailer` → 10.6.6: patch، والمخاطرة قليلة.
2. `esbuild: ">=0.25.0"` نطاقه مفتوح من فوق، فأي install نضيف ممكن يجيب major جديدة. الأفضل `^0.25.x` على الإصدار المقفول دلوقتي.

## Flutter (`app/`)

`flutter pub get --enforce-lockfile` نجح. فيه 104 مكتبة ليها إصدارات أحدث مش متوافقة مع القيود الحالية.

**المكتبات المباشرة المتأخرة** (الحالي → أحدث إصدار ممكن من غير تعارض، ثم الأحدث خالص):

| المكتبة | الحالي | ممكن | الأحدث | ملاحظة |
|---|---|---|---|---|
| firebase_core / firebase_messaging | 3.15.2 / 15.2.10 | 5.1.0 / 17.0.1 | 5.2.0 / 17.1.0 | major. محتاج يتحدّثوا مع بعض ويتجرّب الـ push على Android وWeb |
| flutter_local_notifications | 20.1.0 | 22.3.3 | 23.0.4 | major |
| file_picker | 8.3.7 | 13.6.0 | 13.6.1 | major (5 إصدارات) |
| share_plus / package_info_plus / device_info_plus | 10.1.4 / 8.3.1 / 11.5.0 | 13.3.1 / 10.2.2 / 13.3.0 | نفسه | major، عيلة plus. الأفضل يتحدّثوا مع بعض |
| permission_handler | 11.4.0 | 13.0.2 | 13.1.1 | major. **حساس** (صلاحيات الموقع والكاميرا) |
| geolocator | 13.0.4 | 14.1.2 | 14.2.0 | major. **حساس** (الحضور بالموقع) |
| flutter_map / latlong2 | 7.0.2 / 0.9.1 | 8.3.2 / 0.10.1 | 8.4.0 / 0.10.1 | major |
| local_auth | 2.3.0 | 3.0.2 | 3.0.3 | major (البصمة) |
| flutter_secure_storage | 10.3.4 | 11.2.0 | 11.2.0 | **واقفة عن قصد**: 11.x محتاجة compileSdk 37 (التعليق في pubspec) |
| camera | 0.11.4 | 0.12.0+2 | 0.12.2 | minor (قبل 1.0). **حساس** (سيلفي الحضور) |
| open_filex | 4.7.0 | 5.0.0 | 5.0.0 | major |
| file_saver | 0.2.14 | 0.3.1 | 0.7.0 | مثبّتة بالظبط من غير تعليق يشرح السبب |
| http / provider | 1.6.0 / 6.1.5+1 | 1.7.0 / 6.1.6 | — | minor/patch، والمخاطرة قليلة |
| audioplayers، pdf، printing، intl، url_launcher، shared_preferences، image_picker | — | — | — | patch/minor |

**ترتيب مقترح (كل خطوة في PR لوحدها ومعاها `flutter test` وتجربة على جهاز):**
1. الـ patch/minor: http وprovider وaudioplayers وpdf وprinting وintl وurl_launcher وshared_preferences وimage_picker.
2. عيلة plus (share/package_info/device_info) وopen_filex وfile_picker.
3. firebase_core + firebase_messaging + flutter_local_notifications مع بعض.
4. **الحساسين** (geolocator وpermission_handler وcamera وlocal_auth): بعد تجربة يدوية على Android وiOS لتسجيل الحضور والسيلفي والبصمة.

## Deprecated APIs (Flutter)
- `analysis_options.yaml` لسه بيكتم `deprecated_member_use`، وده متساب عن قصد عشان الـ CI ما يتكسرش.
- لما شغّلنا التحليل من غير الكتم، طلع **722** استخدام. اتصلّح منهم **654** (`withOpacity` → `withValues(alpha:)`)، وفاضل **68**، والتفاصيل في `REMAINING-ISSUES.md`.
