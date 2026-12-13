# THE LAST HUNTER — نسخه اولیه قابل‌بازی (Godot 4.3)

نمونه اولیه (Vertical Slice) یک بازی اکشن سوم‌شخص: Kael در برابر سه دشمن «The Lost».
مدل سه‌بعدی، انیمیشن و صدای واقعی هنوز وجود ندارد؛ Kael و دشمن‌ها کپسول (Placeholder) هستند.

## کنترل

| | موبایل | کیبورد (تست روی کامپیوتر) |
|---|---|---|
| حرکت | نیمه چپ صفحه: جوی‌استیک شناور | WASD / فلش‌ها |
| چرخش دوربین | نیمه راست صفحه: کشیدن انگشت | Q / E |
| ضربه | دکمه ATTACK | J یا Space |
| جاخالی (Dodge) | دکمه DODGE | K یا Shift |

- حرکت و دکمه‌ها هم‌زمان کار می‌کنند (چندلمسی).
- دشمن قبل از ضربه ۰.۵ ثانیه نارنجی می‌شود. همان لحظه Dodge کنی، ضربه به تو نمی‌خورد (در Dodge آسیب‌ناپذیری).
- ضربه به دشمن او را عقب می‌اندازد و گیج می‌کند. با ۲ ضربه می‌میرد.
- اگر Kael بمیرد: «YOU DIED» → یک بار لمس کن تا دوباره شروع شود.

## گرفتن APK از GitHub (بدون نصب چیزی روی کامپیوتر)

1. زیپ را Extract کن. در صفحه‌ی ریپو روی **Add file → Upload files** بزن و همه‌ی چیزهای **داخل** پوشه‌ی Extract‌شده را (نه خود پوشه را) بکش توی صفحه. پوشه‌ی `.github` هم باید جزو آن‌ها باشد (در مک با Cmd+Shift+. پوشه‌های مخفی نمایان می‌شوند). بعد **Commit changes** را بزن. فایل‌های هم‌نامِ قبلی عوض می‌شوند.
2. ساخت APK خودکار شروع می‌شود: تب **Actions** → بالاترین Run را باز کن و چند دقیقه صبر کن تا سبز شود. (ساخت دستی: Actions → «Build Android APK» → Run workflow.)
3. پایین صفحه‌ی همان Run، بخش **Artifacts**: فایل `TheLastHunter-apk-...` را دانلود کن، از حالت zip دربیاور و `.apk` را روی گوشی نصب کن (اجازه‌ی «نصب از منبع ناشناس» لازم است؛ اگر Play Protect هشدار داد، Install anyway).

## امضای APK

- **بدون هیچ تنظیمی (حالت پیش‌فرض):** APK با کلید debug امضا می‌شود. روی هر گوشی نصب می‌شود و برای تست بازی کافی است. در صفحه‌ی Run یک هشدار زرد می‌بینی؛ طبیعی است.
- **APK امضاشده‌ی Release با کلید خودت (اختیاری):** سه Secret بساز: Settings → Secrets and variables → Actions → New repository secret
  - `RELEASE_KEYSTORE_BASE64`
  - `RELEASE_KEYSTORE_USER`
  - `RELEASE_KEYSTORE_PASSWORD`

  مقدارها در فایل `GITHUB_SECRETS.txt` است (جدا از این زیپ به دستت رسیده؛ عمداً داخل ریپو نیست، چون رمز کلید نباید در ریپو باشد). اسم‌ها حساس به حروف بزرگ و کوچک‌اند و باید در **Repository secrets** ساخته شوند. بعد از ساختنشان یک بار دیگر Run workflow را بزن؛ اسم Artifact می‌شود `TheLastHunter-apk-release`.
- اگر فقط بعضی از Secretها را بگذاری، Build خطا می‌دهد و اسم Secretهای کم را می‌نویسد.

## این Workflow چه می‌کند

1. بازی را چند ثانیه بدون صفحه نمایش (headless) اجرا می‌کند و حرکت، Dodge، حمله، AI دشمن و مرگ را تست می‌کند. هر خطای اسکریپت همان‌جا Build را قرمز می‌کند، به‌جای این‌که روی گوشی صفحه سیاه ببینی.
2. وضعیت Secretها را چک می‌کند (release / debug).
3. اگر Secretها هست، کلید را باز می‌کند و بررسی می‌کند با رمز و Alias درست باز می‌شود.
4. APK را Export و امضا می‌کند.

## اگر Build قرمز شد

- روی Run قرمز کلیک کن، مرحله‌ی قرمز را باز کن و متن خطا (خط‌های `::error` یا `SCRIPT ERROR`) را برای من بفرست.
- `Keystore check failed`: رمز یا Alias اشتباه است؛ دوباره از `GITHUB_SECRETS.txt` کپی کن (بدون فاصله اضافه).
- `Signing secrets incomplete`: یکی از سه Secret ساخته نشده یا اسمش غلط است.
- Secretها را در بخش Repository secrets بساز، نه Environment secrets یا Variables.

## امنیت

- فایل `.keystore` و `GITHUB_SECRETS.txt` را هرگز در ریپو آپلود نکن (`.gitignore` جلوی بعضی از این اشتباه‌ها را می‌گیرد، ولی آپلود دستی را نه).
- از فایل `.keystore` یک نسخه پشتیبان نگه دار. بدون آن نمی‌توانی نسخه بعدی همین اپ را روی همان نصب قبلی آپدیت کنی.
- این کلید برای تست و نصب مستقیم است. برای انتشار در Google Play بهتر است بعداً کلید خودت را بسازی یا از Play App Signing استفاده کنی.

## ساختار

```
project.godot            تنظیمات (رندر GL Compatibility برای سازگاری با بیشتر گوشی‌ها، افقی)
export_presets.cfg       تنظیمات خروجی Android
scenes/Main.tscn         صحنه اصلی (فقط اسکریپت Main را صدا می‌زند)
scripts/Main.gd          ساخت محیط، HUD، ساخت بازیکن و دشمن‌ها، تست خودکار (--smoke)
scripts/Player.gd        Kael: حرکت نسبت به دوربین، Dodge، حمله، دوربین چرخشی
scripts/Enemy.gd         The Lost: Idle → Chase → Windup → Recover، Stun، مرگ
scripts/MobileInput.gd   ورودی لمسی چندانگشتی + کیبورد (Autoload)
.github/workflows/       ساخت APK
```

مرحله بعد (طبق سند طراحی): سیستم Hitbox/Hurtbox واقعی، جایگزین‌کردن کپسول‌ها با مدل، اولین مینی‌باس (The Hollow Huntsman).
