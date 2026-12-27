# FramePulse — عداد فريمات الألعاب الحقيقي للآيفون (iPhone 17 Pro · iOS 27+)

تطبيق iOS مبني بـ **SwiftUI (Liquid Glass)** + نواة **Rust (`idevice` 0.1.68)** لتشغيل أي لعبة من الـ App Store مع **Apple Metal Performance HUD** الحقيقي مباشرة من على الآيفون بدون ماك وبدون جيلبريك.

## ليه العداد ده بيظهر فريمات حقيقية 100%؟
- التطبيقات العادية على App Store ممنوعة أمنياً من قراءة فريمات الألعاب التانية (بعضها بيعرض تردد الشاشة الوهمي `CADisplayLink` = 120 ثابت حتى لو اللعبة شغالة على 45 FPS!).
- مفتاح **Show Graphics HUD** في إعدادات Developer على الآيفون بيشتغل فقط مع تطبيقاتك اللي بنيتها بـ Xcode (اللي فيها `get-task-allow`) ومش بيشتغل على ألعاب App Store.
- **FramePulse** بيشتغل عن طريق بروتوكول **iOS 27 On-Device RemotePairing (`RPPairing`) + DVT `ProcessControl` / CoreDevice `AppService`** عبر نفق Loopback محلي (`LocalDevVPN`)، وبيحقن متغيرات بيئة Metal الرسمية (`MTL_HUD_ENABLED=1` و `MTL_HUD_ELEMENTS` وغيرها) لحظة تشغيل اللعبة — فيظهر لك عداد Apple الأصلي بدقة حقيقية لحد **120Hz ProMotion** مع زمن الفريم (ms) ووقت الـ GPU والحرارة واستهلاك الرام!

## المتطلبات على جهازك (iPhone 17 Pro · iOS 27+)
1. تفعيل **Developer Mode** من: `الإعدادات ← الخصوصية والأمان ← نمط المطور (Developer Mode)`.
2. تثبيت تطبيق **LocalDevVPN** (مجاني على App Store) وتفعيله (أو استخدام نفق SideStore WireGuard). البيانات لا تخرج من الآيفون إطلاقاً.
3. تثبيت ملف `FramePulse.ipa` على الآيفون باستخدام **SideStore / AltStore / Sideloadly** أو **Xcode 27**.

## طريقة استخراج ملف `.ipa` (حتى لو معندكش Mac)
1. ارفع مجلد `FramePulse` على Repository خاص بيك على GitHub.
2. ادخل على **Actions ← Build FramePulse IPA (iOS 27) ← Run workflow**.
3. بعد انتهاء البناء، حمّل ملف **`FramePulse.ipa`** من الـ Artifacts.
4. ثبّته على الآيفون عبر **SideStore / AltStore / Sideloadly**.

### أو لو عندك Mac (Xcode 27 + Rust + XcodeGen):
```bash
chmod +x scripts/build-rust.sh
./scripts/build-rust.sh device
brew install xcodegen
xcodegen generate
open FramePulse.xcodeproj
```

## خطوات التشغيل أول مرة على iPhone 17 Pro (iOS 27)
1. شغّل **LocalDevVPN** واتأكد إنه متصل (`Connected`).
2. افتح **FramePulse ← تبويب الربط (Setup) ← اضغط (بدء الربط المباشر)**.
3. افتح `الإعدادات ← الخصوصية والأمان ← Developer Mode ← اضغط Pair with FramePulse`.
4. هيوصلك إشعار فيه **كود من 6 أرقام** (ومنسوخ تلقائياً) — اكتبه في الإعدادات.
5. ارجع لـ **FramePulse ← تبويب الألعاب ← اضغط تحديث ← اختار اللعبة ← تشغيل**!

> **ملاحظة مهمة للألعاب التنافسية (Anti-Cheat):** تشغيل الألعاب عن طريق قناة DVT/CoreDevice قد يرفضه نظام الحماية في بعض الألعاب التنافسية الصارمة أو يرفض فتحها في وضع التصحيح. اختبر بحساب ثانوي في الألعاب التنافسية أولاً.
