# P08 · نامزد اتصال عملیاتی IR

مبنای تغییر `d17fa11d678ea16ab3fd82931659e736fc1a262f` در Draft PR #484 است. این نامزد از Supabase Edge Functions موجود پروژه و قراردادهای P05، P06 و P07 استفاده می‌کند. هیچ میزبان، پراکسی، پایگاه داده یا سرویس تازه‌ای لازم نیست. توابع انتشار و ارسال موجود بدون تغییر می‌مانند.

## مسیر اجرا در بسته

- تابع `plato-land-tournament-engine` پنج مسیر شناخته‌شده P08 را به handlers موجود می‌رساند. ورودی فقط مبدأ IR را برای مرورگر می‌پذیرد. خواندن عمومی برای مسیرهای موجود مجاز است. همهٔ عملیات نوشتن و مسیرهای مدیریت به توکن کاربر تأییدشده با `/auth/v1/user` نیاز دارند. نقش مالک و مجوز بخش همان‌جا در P05/P06/P07 کنترل می‌شوند.
- برای خواندن‌های عمومی تابع باید بدون اعتبارسنج اجباری JWT در gateway بسته‌بندی شود، مانند مسیرهای عمومی موجود پروژه. خود ورودی Edge توکن هر درخواست دارای Authorization را با Auth همان پروژه اعتبارسنجی می‌کند؛ عملیات خصوصی فاقد توکن یا دارای توکن نامعتبر رد می‌شوند.
- سمت سرور `P08_RUNTIME_ENABLED=true` و `P08_DATABASE_URL` لازم‌اند. URI فقط برای نقش اختصاصی `p08_ir_service` در Secret Store تنظیم شود. اتصال باید TLS با تأیید گواهی داشته باشد. `P08_DATABASE_CA` فقط اگر گواهی معتبر مقصد مورد نیاز است. اتصال باید مستقیم یا از pooler در حالت session باشد. ورود با postgres یا service_role پذیرفته نمی‌شود.
- بررسی در زمان اتصال، انطباق session_user/current_user، نبود امتیاز مدیریتی یا عضویت نقش‌های گسترده، نبود مالکیت جدول توسط runtime و امکان SET به نقش نویسنده مستند P03 را کنترل می‌کند. اتصال پس از استفاده از pool خارج می‌شود تا session خراب یا باقی‌مانده claim/RLS به درخواست بعد نرسد. این گارد جایگزین آزمون مجوزهای مؤثر و RLS نیست.
- مرورگر با `VITE_P08_API_TRANSPORT=supabase` به تابع Edge متصل می‌شود. بدون این تنظیم همان مسیر ایزولهٔ `/api` باقی است. پرچم‌های `VITE_P05_ADAPTIVE_ADMIN`، `VITE_P06_PUBLICATION` و `VITE_P07_PREDICTIONS` جداگانه و فقط با تأیید مرحلهٔ مربوط روشن شوند.
- ارسال تلگرام با پیش‌فرض خاموش است. در صورت مجوز مستقل، `P08_TELEGRAM_ENABLED=true` با توکن بات موجود و مقصد دقیق `P08_TELEGRAM_CHAT_ID` تنظیم می‌شود. تأیید دستی، کنترل هش پیش‌نمایش، رزرو یکتا و عدم تکرار خودکار همان کنترل‌های P06 باقی می‌مانند.

## توقف‌های انتشار

۱. نسخه‌های SQL P02 تا P07 در مسیر نامزد باقی مانده‌اند. ابتدا آشتی ledger و نصب/برگشت روی کپی هم‌ارز مقصد طبق C5 تأیید شود.
۲. نقش runtime در Production ایجاد یا grant نشده است. در کپی مقصد مجوز واقعی را با اتصال اختصاصی آزمایش کنید: SELECT و قفل ردیف‌های مورد نیاز Admin/Publication/Prediction؛ فراخوانی helperهای احراز مجوز و RPCهای موجود؛ نوشتن فقط در جداول موتور و ردیف‌های مجاز؛ و SET محدود به نویسنده P03 برای بازی و رتبه‌بندی. SELECT اسمی کافی نیست؛ RLS، UPDATEِ لازم برای row locks، مالکیت توابع و grantهای مؤثر باید در مسیر عادی API بررسی شوند. از اعطای مالکیت، BYPASSRLS یا عضویت service_role برای رفع خطای مجوز استفاده نشود.
۳. آزمون هدفمند ingress با Auth تزریقی و کنترل چرخهٔ اتصال اجرا شده است. اتصال واقعی Edge به پایگاه هدف، مجوزهای مؤثر و deployment bundler مقصد هنوز در محیط تأییدشده اثبات نشده‌اند. تا تکمیل این شروط و binding دقیق R114، وضعیت انتشار NO-GO است.

## ترتیب برگشت امن

۱. در عملیات مجاز، ابتدا `P08_TELEGRAM_ENABLED` و `P08_RUNTIME_ENABLED` را خاموش کنید تا ورود درخواست‌های تازه و ارسال متوقف شود.
۲. با R114 بسته IR پیشین را از Backup همان Deploy بازگردانید. SHA و پاسخ مسیرهای قبلی را با رسید تطبیق دهید. پرچم‌های P05/P06/P07 و انتقال Edge در build قبلی خاموش بمانند.
۳. تنظیمات تابع و Secretها فقط در صورت تأیید مستقل جمع شوند. داده‌های P08 و رسیدهای ارسال حفظ شوند. برگشت SQL مسیر جداگانه است و به طرح آزموده‌شده روی کپی هم‌ارز و مجوز جداگانه نیاز دارد.

هیچ تنظیم، Secret، role، migration یا استقرار Production با این مرحله اعمال نشده است.


## CM16 — نصب خاموش مصوب مالک، 2026-12-17
- نصب خاموش و فعال‌سازی مستقل با تأیید مالک مجاز شده است. آزمون موفق نصب/بازگشت CM14 روی کپی محفوظ است.
- نامزد کد 139f3481af1f2990ef887b7365e12d9a3a60a069: قفل ثابت installationOnly=true پیش از configure هر اتصال PostgreSQL، Auth و Telegram را قطع می‌کند؛ صرف تنظیم env نمی‌تواند این نسخه را فعال کند. ۲۴ فایل وابستگی دقیق همان SHA به Edge موجود Supabase ارسال شدند. تابع جدید plato-land-tournament-engine نسخه ۱، verify_jwt=true، ID 7fc5f66a-c0a9-4082-958d-ae3e77ade9c7، bundle SHA256 04a14d350541c7543b50e5c49c843cc2d88c623438fb94096a757846e95a302a ثبت و بازخوانی شد. آزمون مسیر واقعی بدون Authorization با UNAUTHORIZED_NO_AUTH_HEADER رد شد. این استقرار نه انتشار سایت IR است و نه آزمون اتصال DB.
- هیچ نقش یا Secret ساخته نشده، SQL P02–P07 روی Production اجرا نشده، هیچ رویداد یا Telegram فعال نشده است. Production 17.11 است؛ کپی آزمون 17.12 بود. قبل از نصب DB باید پیش‌شرط‌های کاتالوگ و ledger همان مقصد و بازگشت غیرمخرب احراز شوند.

### قرارداد دسترسی موردنیاز، هنوز اعمال نشده
نقش p08_ir_service فقط با LOGIN اختصاصی و NOINHERIT/NOBYPASSRLS/NOSUPERUSER/NOCREATEROLE/NOCREATEDB/NOREPLICATION؛ بدون مالکیت، بدون عضویت anon/authenticated/service_role/postgres. مجوز SET تنها به p08_match_writer، بدون INHERIT. اتصال از Secret Store با TLS verify-full؛ هر درخواست با Auth معتبر، claim تراکنشی و قطع session. قبل از صدور credential، همه grantهای PUBLIC و سیاست‌های مؤثر همان مقصد بازخوانی شوند. هیچ grant عمومی یا تغییر سیاست نقش‌های فعلی مجاز نیست.

| سطح | عملیات استخراج‌شده از handler | مرز RLS / آزمون |
| --- | --- | --- |
| P05 admin | SELECT tournaments, registrations, registration_members, league_series, p02_config/league_game/legacy_link؛ INSERT ستون‌های مشخص tournaments؛ UPDATE status, registration_open, platform_settings, completed_at؛ RPC activate/lock/review/replace؛ helper has_role/can_manage/p02_is_eligible | ایجاد فقط draft با مالک و created_by=auth.uid؛ تغییر فقط رویداد opt-in و بخش مجاز؛ عدم دسترسی به ثبت‌نام و رویداد خارج از scope |
| P03/P04 | SELECT matches, draws, group stage/audit؛ INSERT/UPDATE محدود group stage/audit؛ INSERT/UPDATE draws و INSERT history؛ مسیر match/standing فقط SET writer | انطباق scope رویداد و مدیر بخش؛ ثبت نتیجه و history اتمی؛ جلوگیری از cross-event و دسترسی مستقیم writer خارج از scope |
| P06 publication | SELECT publication/config/tournaments و داده خام لازم برای ساخت projection؛ INSERT/UPDATE publication و delivery | خواندن عمومی فقط projection فعال و public؛ داده خام فقط مالک/مدیر مجاز؛ ارسال خاموش و عدم تکرار |
| P07 predictions | SELECT سؤال، پاسخ خود یا پاسخ‌ها برای ارزشیابی مالک، کلیدها، evaluation؛ INSERT سؤال/پاسخ/کلید/evaluation، UPDATE status سؤال؛ خواندن براکت legacy فقط allowlist؛ registry_roster/revision و توابع/تاریخچه بازیکن برای مالک | پاسخ فقط auth.uid، سؤال منتشر و باز، مدیر فقط مالک؛ عدم دسترسی به پاسخ سایرین؛ عدم خواندن legacy خارج از allowlist؛ مالکیت registry/تاریخچه، عدم تغییر داده قدیمی |

این جدول inventory و مرزهای پذیرش است، نه SQL grant آماده یا مجوز تأییدشده. موارد قفل ردیف FOR UPDATE/FOR SHARE نیازمند UPDATE محدود و RLS هم‌ارز هستند؛ دادن SELECT اسمی یا نقش postgres راه‌حل نیست. مسیرهای مثبت/منفی با هویت واقعی و آزمون TLS باید پیش از بازکردن installationOnly و تغییر verify_jwt اجرا شوند. دروازه انتشار R114 همچنان برقرار است.
