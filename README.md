# Flows iOS

GoFlows kişisel finans uygulamasının iPhone sürümü (SwiftUI, iOS 17+). Android sürümü
[Flows_Android](https://github.com/Phantom25867/Flows_Android) ile aynı veri modelini, kategori
kimliklerini, para birimi kurallarını ve 10 dilin çevirilerini kullanır.

## Kurulum (Mac)

1. Xcode 26 veya üstü (Firebase 13 bunu gerektirir) ve XcodeGen:
   ```sh
   brew install xcodegen
   ```
2. Firebase: [Firebase konsolunda](https://console.firebase.google.com) Android uygulamasının bulunduğu
   projeye **iOS uygulaması** ekle (bundle ID: `app.flowsbudget`), `GoogleService-Info.plist`
   dosyasını indir ve `GoFlows/Resources/GoogleService-Info.plist` yoluna koy. Dosya yoksa uygulama
   açılır ama giriş ekranı uyarı gösterir ve giriş yapılamaz.
3. Projeyi üret ve aç:
   ```sh
   xcodegen generate
   open GoFlows.xcodeproj
   ```
4. Xcode'da **GoFlows** hedefi → *Signing & Capabilities* → kendi Apple Developer takımını seç.
   Kendi iPhone'unda denemek için ücretsiz Apple hesabı yeterli; TestFlight/App Store için ücretli
   Apple Developer Program üyeliği gerekir.
5. Çalıştır: ⌘R. Testler: ⌘U.
6. Apple ile giriş: uygulama `com.apple.developer.applesignin` yetkisini ister (`project.yml` → `entitlements`).
   Apple Developer'da `app.flowsbudget` App ID'sinde **Sign In with Apple** açılmalı ve Firebase konsolunda
   Authentication → Sign-in method → **Apple** sağlayıcısı etkinleştirilmeli. Ücretsiz (kişisel) Apple hesabı bu
   yetkiyi imzalayamaz; ücretsiz hesapla cihazda denerken *Signing & Capabilities*'ten "Sign In with Apple"ı geçici
   olarak kaldır.

`GoFlows.xcodeproj` repoya eklenmez; `project.yml` değiştikçe `xcodegen generate` tekrar çalıştırılır.

## Yapı

| Klasör | İçerik |
| --- | --- |
| `GoFlows/Domain` | Saf Swift iş mantığı (Android'deki saf Kotlin dosyalarının karşılığı): para birimi/ülke, kurlar, hesap bakiyeleri, bütçe dönemi ve aylık özet, yaklaşan ödemeler, tutar biçimleme. Birim testli. |
| `GoFlows/Data` | SwiftData modelleri (Room tablolarıyla aynı alanlar), kullanıcı bazlı depo (`UserDataStore`), `FinanceStore`, döviz kuru deposu, Firebase `AuthManager`. |
| `GoFlows/Features` | SwiftUI ekranları: Giriş, Genel Bakış, İşlemler, işlem düzenleyici, Ayarlar. |
| `GoFlows/Core` | Çeviri yardımcıları (`L`, `LP`), tema renkleri, Material → SF Symbols ikon eşlemesi. |
| `tools/i18n` | Çeviriler (`<dil>.tsv`, Android ile aynı anahtarlar) ve `generate_ios.py`. |

## Çeviriler

Metinler kodda sabit yazılmaz. `tools/i18n/<dil>.tsv` dosyaları Android reposundakiyle aynı anahtar
setini kullanır; iOS'a özgü anahtarlar `ios_` önekiyle eklenir. Düzenledikten sonra:

```sh
python3 tools/i18n/generate_ios.py
```

Bu komut her dil için `GoFlows/Resources/<dil>.lproj/Localizable.strings` üretir ve eksik anahtar ya da
belirteç uyuşmazlığında hata verir. Kodda `L("anahtar", arg...)` ve çoğullar için `LP("anahtar", sayı)`
kullanılır. Uygulama dili Ayarlar → Bölgesel ayarlar → Uygulama Dili'nden seçilir (`LanguageState`).

## Veri

Android'de olduğu gibi her Firebase kullanıcısının verisi cihazda ayrı tutulur
(`goflows_<uid>.store` ve `goflows_prefs_<uid>`). Firestore'a yalnızca `users/{uid}` profil belgesi yazılır;
işlemler cihazlar arasında henüz eşitlenmez.

## Yedekleme

Ayarlar > Hesap > Yedekleme ve Dışa Aktarma: JSON yedek (paylaş), kendine e-posta, Google Drive ve CSV.
Yedek biçimi Android ile aynıdır; Android'de alınan yedek iPhone'a geri yüklenebilir.

Google Drive yalnızca `drive.file` yetkisini kullanır ve yedekleri Drive'da görünür bir `GoFlows` klasörüne yazar.
iOS istemcisi `GoogleService-Info.plist` içindeki `CLIENT_ID` ile çalışır; Google Cloud projesi `flowsbudget`'ta
Drive API ve OAuth izin ekranı (Android için zaten açılmış olmalı) etkin olmalı. URL şeması (`REVERSED_CLIENT_ID`)
`project.yml`'dedir; plist değişirse onu da güncelle.

## CI

`.github/workflows/ios.yml` her push'ta macOS üzerinde projeyi üretir, imzasız derler ve testleri
simülatörde çalıştırır.

### TestFlight'a yükleme

`.github/workflows/testflight.yml` elle başlatılır (Actions → TestFlight'a yükle → Run workflow); imzalayıp yükler, Mac gerekmez.
Bir kez `ASC_KEY_P8` depo gizli değeri eklenir: App Store Connect'teki "GitHub TestFlight" anahtarının (`AA7KT9XACZ`, rol
**Admin**; bulut imzalama bunu ister) `.p8` içeriği. Anahtar yenilenirse kimliği iş akışında da güncellenir. Derleme numarası çalıştırma numarasıdır.

## Yol haritası

- [x] Aşama 1: giriş, Genel Bakış, İşlemler, işlem düzenleyici, Ayarlar, 10 dil
- [x] Aşama 2: Bütçe ve kategori limitleri, birikim hedefi, Raporlar
- [x] Aşama 3: Hesaplar ve transferler, Yatırımlar
- [x] Aşama 4: Fiş tarama (VisionKit + Vision), sesle gider, bildirimler, Face ID, JSON yedek ve CSV
- [x] Android ile eşitleme: 10 renk teması, açık/koyu mod, yeni ayar düzeni (Android ffbec28)
- [x] Aile bütçesi: ortak aile alanı (kurma, davet koduyla katılma, ortak işlemler, limitler, üyeler); Genel Bakış'taki Aile kartı ve Ayarlar → Bütçe'den açılır
