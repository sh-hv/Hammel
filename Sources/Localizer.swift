import SwiftUI

/// App language. Default follows the device: Arabic device -> Arabic, anything else -> English.
/// A manual choice in Settings is saved and always wins.
final class Localizer: ObservableObject {
    static let shared = Localizer()

    @Published var currentLanguage: String {
        didSet { UserDefaults.standard.set(currentLanguage, forKey: "selectedLanguage") }
    }

    private init() {
        if let saved = UserDefaults.standard.string(forKey: "selectedLanguage"), saved == "ar" || saved == "en" {
            currentLanguage = saved
        } else {
            let first = (Locale.preferredLanguages.first ?? "en").lowercased()
            currentLanguage = first.hasPrefix("ar") ? "ar" : "en"
        }
    }

    func string(_ key: String) -> String {
        Self.table[key]?[currentLanguage] ?? Self.table[key]?["en"] ?? key
    }

    private static let table: [String: [String: String]] = [
        "app_name": ["ar": "حمّل", "en": "Hammel"],
        "now_playing": ["ar": "يعمل الآن", "en": "Now Playing"],
        "queue_title": ["ar": "قائمة التشغيل", "en": "Up Next"],
        "sleep_timer": ["ar": "مؤقت النوم", "en": "Sleep timer"],
        "sleep_off": ["ar": "إيقاف المؤقت", "en": "Turn off timer"],
        "minutes_short": ["ar": "دقيقة", "en": "min"],
        "stop_player": ["ar": "إيقاف المشغّل", "en": "Stop player"],
        "search_tab": ["ar": "بحث", "en": "Search"],
        "settings_tab": ["ar": "الإعدادات", "en": "Settings"],
        "enter_username": ["ar": "أدخل اسم المستخدم", "en": "Enter username"],
        "enter_url": ["ar": "أدخل الرابط", "en": "Enter URL"],
        "video_label": ["ar": "فيديو", "en": "Video"],
        "image_label": ["ar": "صورة", "en": "Image"],
        "no_results": ["ar": "لا توجد نتائج", "en": "No results"],
        "alert_title": ["ar": "تنبيه", "en": "Alert"],
        "ok_button": ["ar": "حسناً", "en": "OK"],
        "download_success_title": ["ar": "تم الحفظ", "en": "Saved"],
        "download_success_message": ["ar": "تم حفظ الوسائط", "en": "Media saved"],
        "download_failed_title": ["ar": "فشل الحفظ", "en": "Save failed"],
        "download_failed_message": ["ar": "لم يتم حفظ الوسائط", "en": "Could not save"],
        "empty_input_error": ["ar": "أدخل نصاً صالحاً", "en": "Enter valid text"],
        "invalid_url_error": ["ar": "رابط غير صالح", "en": "Invalid URL"],
        "delete": ["ar": "حذف", "en": "Delete"],
        "language_section": ["ar": "اللغة", "en": "Language"],
        "arabic": ["ar": "العربية", "en": "Arabic"],
        "english": ["ar": "الإنجليزية", "en": "English"],
        "theme_section": ["ar": "المظهر", "en": "Theme"],
        "light_theme": ["ar": "فاتح", "en": "Light"],
        "dark_theme": ["ar": "داكن", "en": "Dark"],
        "system_theme": ["ar": "النظام", "en": "System"],
        "color_section": ["ar": "لون التطبيق", "en": "App Color"],
        "color_original": ["ar": "الأصلي", "en": "Original"],
        "color_blue": ["ar": "أزرق", "en": "Blue"],
        "color_pink": ["ar": "وردي", "en": "Pink"],
        "color_green": ["ar": "أخضر", "en": "Green"],
        "color_purple": ["ar": "بنفسجي", "en": "Purple"],
        "about_section": ["ar": "حول التطبيق", "en": "About"],
        "developer": ["ar": "المطور", "en": "Developer"],
        "channel": ["ar": "القناة", "en": "Channel"],
        "warning_title": ["ar": "تنبيه", "en": "Warning"],
        "warning_message": ["ar": "أبرئ ذمتي من أي استخدام غير لائق", "en": "I absolve myself of any inappropriate use"],
        "permission_denied": ["ar": "أذن المعرض مطلوب", "en": "Gallery permission needed"],
        "snapchat": ["ar": "سناب شات", "en": "Snapchat"],
        "facebook": ["ar": "فيسبوك", "en": "Facebook"],
        "instagram": ["ar": "انستغرام", "en": "Instagram"],
        "twitter": ["ar": "تويتر", "en": "Twitter"],
        "tiktok": ["ar": "تيك توك", "en": "TikTok"],
        "pinterest": ["ar": "بنترست", "en": "Pinterest"],
        "quick_search": ["ar": "آخر عمليات البحث", "en": "Search History"],
        "no_history": ["ar": "لا توجد عمليات بحث سابقة", "en": "No history"],
        "close": ["ar": "إغلاق", "en": "Close"],
        "clear": ["ar": "مسح", "en": "Clear"],
        "click_here": ["ar": "اضغط هنا", "en": "Click here"],
        "items_available": ["ar": "العناصر المتاحة", "en": "items available"],
        "selected": ["ar": "المختارة", "en": "Selected"],
        "download_selected": ["ar": "تحميل المختارة", "en": "Download Selected"],
        "username_format": ["ar": "@", "en": "@"],
        "onboarding_feature1_title": ["ar": "تحميل الوسائط", "en": "Download Media"],
        "onboarding_feature1_desc": ["ar": "حمّل ما تشاء — فيديوهات، صور، Reels، وحتى الستوريات.", "en": "Download whatever you like — videos, images, Reels, and even stories."],
        "onboarding_feature2_title": ["ar": "وضع التخفي", "en": "Incognito Mode"],
        "onboarding_feature2_desc": ["ar": "ابقَ مخفياً. تصفّح الستوريات وعلّمها كمشاهدة فقط عندما تريد.", "en": "Stay unseen. View stories and mark them as seen only when you want to."],
        "onboarding_feature3_title": ["ar": "تأكيد", "en": "Confirmation"],
        "onboarding_feature3_desc": ["ar": "هل تخشى الإعجابات العرضية؟ الآن يمكنك الاسترخاء.", "en": "Worried about accidental likes? Now you can relax."],
        "onboarding_feature4_title": ["ar": "بساطة", "en": "Simplicity"],
        "onboarding_feature4_desc": ["ar": "إعدادات مرنة وبديهية — كلها مصممة خصيصاً لك.", "en": "Flexible, intuitive settings — all tailored to you."],
        "onboarding_feature5_title": ["ar": "والمزيد", "en": "And More"],
        "onboarding_feature5_desc": ["ar": "يحتوي التطبيق أدوات إضافية للراحة والخصوصية.", "en": "The app includes additional tools for comfort and privacy."],
        "onboarding_note": ["ar": "إعدادات حمّل متاحة عبر الضغط المطول على أي تبويب", "en": "Hammel settings are available via long press on any tab"],
        "onboarding_continue": ["ar": "متابعة", "en": "Continue"],
        "downloads_tab": ["ar": "التحميلات", "en": "Downloads"],
        "downloading_section": ["ar": "جارٍ التحميل", "en": "Downloading"],
        "finished_section": ["ar": "تم التحميل", "en": "Completed"],
        "no_active_downloads": ["ar": "لا توجد تحميلات جارية", "en": "No active downloads"],
        "no_finished_downloads": ["ar": "لا توجد ملفات محمّلة بعد", "en": "Nothing downloaded yet"],
        "state_paused": ["ar": "متوقف مؤقتاً", "en": "Paused"],
        "state_merging": ["ar": "جارٍ دمج الصوت والفيديو…", "en": "Merging audio and video…"],
        "state_failed": ["ar": "فشل التحميل", "en": "Download failed"],
        "state_starting": ["ar": "جارٍ البدء…", "en": "Starting…"],
        "pause": ["ar": "إيقاف مؤقت", "en": "Pause"],
        "resume": ["ar": "استئناف", "en": "Resume"],
        "cancel": ["ar": "إلغاء", "en": "Cancel"],
        "retry": ["ar": "إعادة المحاولة", "en": "Retry"],
        "share": ["ar": "مشاركة", "en": "Share"],
        "save_to_photos": ["ar": "حفظ في الصور", "en": "Save to Photos"],
        "saved_to_photos": ["ar": "تم الحفظ في الصور", "en": "Saved to Photos"],
        "download_button": ["ar": "تحميل", "en": "Download"],
        "added_to_downloads": ["ar": "أُضيف إلى التحميلات", "en": "Added to Downloads"],
        "choose_platform": ["ar": "اختر المنصة", "en": "Choose platform"],
        "username_placeholder": ["ar": "اسم المستخدم", "en": "username"],
        "link_placeholder": ["ar": "الرابط", "en": "link"],
        "youtube": ["ar": "يوتيوب", "en": "YouTube"],
        "quality_header": ["ar": "اختر الجودة", "en": "Choose quality"],
        "audio_only": ["ar": "صوت فقط", "en": "Audio only"],
        "download_all": ["ar": "تحميل الكل", "en": "Download all"],
        "sound_label": ["ar": "الصوت", "en": "Sound"],
        "sleep_end_track": ["ar": "عند نهاية المقطع", "en": "End of track"],
        "repeat_off": ["ar": "التكرار: إيقاف", "en": "Repeat: off"],
        "repeat_all": ["ar": "التكرار: الكل", "en": "Repeat: all"],
        "repeat_one": ["ar": "التكرار: مقطع واحد", "en": "Repeat: one"],
        "audio_label": ["ar": "صوت", "en": "Audio"],
        "yt_invalid": ["ar": "هذا الرابط غير مدعوم", "en": "This link is not supported"],
        "engine_failed": ["ar": "تعذّر تشغيل محرك الاستخراج", "en": "The extractor engine could not start"],
        "extract_failed": ["ar": "تعذّر تحليل الرابط", "en": "Could not analyze the link"],
        "link_expired": ["ar": "انتهت صلاحية الرابط، أعد المحاولة", "en": "The link expired, try again"],
        "youtube_engine_section": ["ar": "محرك الاستخراج", "en": "Extractor Engine"],
        "engine_source": ["ar": "المصدر", "en": "Source"],
        "engine_builtin": ["ar": "المدمج في التطبيق", "en": "Built into the app"],
        "engine_imported": ["ar": "ملف مستورد", "en": "Imported file"],
        "engine_version": ["ar": "الإصدار", "en": "Version"],
        "engine_file": ["ar": "الملف", "en": "File"],
        "engine_import": ["ar": "استيراد ملف extractor", "en": "Import extractor file"],
        "engine_reset": ["ar": "استعادة الافتراضي", "en": "Restore default"],
        "engine_import_ok": ["ar": "تم استيراد الملف وتفعيله", "en": "File imported and activated"],
        "engine_import_bad": ["ar": "ملف غير صالح", "en": "Invalid file"],
        "engine_reset_done": ["ar": "تمت استعادة المحرك الافتراضي", "en": "Default engine restored"],
        "engine_hint": ["ar": "الملف كود JavaScript يعمل داخل التطبيق، استورد ملفات تثق بها فقط.", "en": "The file is JavaScript that runs inside the app. Import only files you trust."],
        "downloads_section": ["ar": "التحميلات", "en": "Downloads"],
        "save_photos_toggle": ["ar": "حفظ نسخة في تطبيق الصور", "en": "Also save a copy to Photos"],
        "files_hint": ["ar": "الملفات تظهر في: الملفات ← على iPhone ← Hammel ← Downloads", "en": "Files appear in: Files > On My iPhone > Hammel > Downloads"],
        "support": ["ar": "الدعم", "en": "Support"],
        "notif_done": ["ar": "اكتمل التحميل", "en": "Download complete"],
        "notif_failed": ["ar": "فشل التحميل", "en": "Download failed"],
        "kind_video": ["ar": "فيديو", "en": "Video"],
        "kind_audio": ["ar": "صوت", "en": "Audio"],
        "kind_image": ["ar": "صورة", "en": "Image"],
        "file_missing": ["ar": "الملف غير موجود", "en": "File not found"],
        "state_saving": ["ar": "جارٍ الحفظ…", "en": "Saving…"],
        "no_data_error": ["ar": "لم يتم استلام بيانات", "en": "No data received"],
        "parsing_error": ["ar": "تعذّر قراءة النتيجة", "en": "Could not read the result"]
    ]
}

extension String {
    func localized() -> String { Localizer.shared.string(self) }
}
