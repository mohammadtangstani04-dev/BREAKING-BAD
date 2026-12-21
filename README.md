# BREAKING BAD — Roksan MTA Roleplay
پنل خصوصی مدیریت گنگ بریکینگ بد برای نقش‌آفرینی داخل Roksan MTA.

## امکانات
- ثبت‌نام با وضعیت انتظار؛ ورود به امکانات فقط پس از تأیید مدیر
- ثبت گزارش هفتگی، امتیاز، تعداد وین‌ها و منابع جمع‌آوری‌شده داخل بازی
- اتصال هر حساب تأییدشده به یک عضو فعال گنگ توسط مدیر
- آرشیو تصویر و ویدیو با Supabase Storage
- تأیید، رد و تعلیق اعضا
- ثبت ورودی و خروجی بودجه داخل بازی
- دسترسی‌ها با Supabase Row Level Security

## انتشار در GitHub Pages
در مخزن GitHub به Settings → Pages برو و Build and deployment را روی GitHub Actions قرار بده. سپس workflow اجرا می‌شود.
آدرس پروژه: https://mohammadtangstani04-dev.github.io/BREAKING-BAD/

## راه‌اندازی دیتابیس
1. محتوای supabase/schema.sql را یک بار در Supabase SQL Editor اجرا کن.
2. در Supabase Authentication → URL Configuration آدرس GitHub Pages بالا را در Site URL و Redirect URLs وارد کن.
3. بعد از اولین ثبت‌نام خودت، در SQL Editor این دستور را با ایمیل خودت اجرا کن:
update public.crew_profiles set role='leader',status='active' where email='YOUR_EMAIL';
4. مدیر هنگام تأیید هر درخواست، یک عضو فعال را به‌عنوان معرف انتخاب می‌کند؛ بدون اتصال به عضو فعال، حساب فعال نمی‌شود.

کلید موجود در index.html کلید عمومی publishable است؛ کلید service_role یا secret را در سایت منتشر نکن. این پنل برای نقش‌آفرینی داخل بازی است.