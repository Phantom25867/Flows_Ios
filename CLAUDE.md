# CLAUDE.md

GoFlows iOS: Android uygulamasının (Phantom25867/Flows_Android, Kotlin/Compose) SwiftUI karşılığı.
Hedef iOS 17+, SwiftData, Firebase Auth + Firestore (SPM). Proje `project.yml` ile XcodeGen'den üretilir.

## Kurallar

- Uygulamanın adı **Flows** (Aralık 2026). Kullanıcıya görünen her yerde "Flows" yazılır; Android tsv'leri
  eşitlenirken metinlerdeki "GoFlows" → "Flows" yapılır. Bundle ID, Android gibi `app.flowsbudget`'tır (24 Aralık 2026;
  öncesi `com.gokhan.goflows`). Xcode target/klasör adları ve depolama adları değişmez. Drive klasörü Android'deki gibi `Flows`'tur; eski `GoFlows` klasörü ilk kullanımda
  yeniden adlandırılır.

- Kullanıcıyla Türkçe konuş. Kod yorumları Türkçe.
- Kullanıcıya görünen metin kodda sabit yazılmaz: `tools/i18n/<dil>.tsv` (13 dil: Android ile aynı; Çince `zh-Hans`/`zh-Hant`, Felemenkçe `nl`) + `python3 tools/i18n/generate_ios.py`.
  Android ile ortak anahtarlar korunur; iOS'a özgü yeni anahtarlar `ios_` önekiyle eklenir. Belirteçler `%1$s`
  biçimindedir ve iOS'ta `%1$@` olur; `L()` tüm argümanları metne çevirir.
- Davranış Android ile eşleşmeli: bir hesabı (bütçe özeti, yaklaşan ödemeler, bakiyeler, kur çevirisi)
  değiştirmeden önce Android'deki karşılığına bak. Transferler hiçbir zaman gelir/gider sayılmaz.
- Her kayıt kendi `currencyCode`'unda saklanır; toplamlar `FinanceStore.displayTransactions` ile ana birime
  çevrilir. Yazma yolları gösterim kopyasını değil `store.original(of:)` ile özgün kaydı kullanır.
- `GoFlows/Domain` saf Swift kalır (SwiftUI/SwiftData/Firebase yok) ki Linux'ta da `swift test` ile test edilebilsin.
- Mac yoksa derleme doğrulaması GitHub Actions (`.github/workflows/ios.yml`) ile yapılır.

## Android ile eş davranışlar (22 Aralık 2026, Android d08f376)

- Kayıt ekleme/düzenleme `FinanceStore.saveTransaction` ile yapılır; tekrar planı kuralları `Domain/TransactionRules.swift`'tedir
  (saf, test edilir).
- Silme onay sormaz: `deleteWithUndo` siler, `FinanceStore.notice` "Geri Al" çubuğunu 4 sn gösterir (`View.noticeBar`,
  üst üste açılan her sayfada ayrı eklenir). Süre dolunca `dismissNotice` silmeyi kesinleştirir.
- Ana para birimi değişikliği `requestMainCurrency` ile sorulur (`Features/Settings/MainCurrencyDialogs.swift`): kayıtlar
  kendi biriminde kalır ya da bugünkü kurla kalıcı çevrilir. Ülke değişince para birimi önerilir.
- Genel Bakış kartları Android gibi kendi tam ekran sayfalarını açar (GFDetailFrame): Birikim/Hedefler → SavingsView, Kartlarım → CreditCardSpendingView, Ödemeler ve Kategori Limitleri → tek bölümlük BudgetView(onlySection:). E-posta/şifre hesabında doğrulanmamış adres önce VerifyEmailView'a düşer; ilk açılış tek ekranda ülke, dil ve para birimi sorar.
- Uygulama kilidi ayrı pencerededir (`LockWindow`), açık sayfaların da üstünü örter; 60 sn'den kısa çıkışta kilitlenmez.
- Web'de özel kategorilere konan limitler telefonda gösterilmez ama buluta geri yazılır (`CloudBudget.splitLimits`).
- iOS'a özgü olduğu için ayrılan yerler: fiş OCR'ında eğiklik düzeltme ve KDV karşılaştırması, günlük hatırlatıcının yerel
  bildirimle kurulması, çökme raporu ayarının olmaması.

## Bulut eşitlemesi ve hesap silme

- Firestore asıl kaynaktır; SwiftData ve UserDefaults yerel kopyadır. Veri modeli ve güvenlik kuralları Flows_Web
  deposundadır (`docs/veri-modeli.md`, `firestore.rules`); `Domain/CloudModels.swift` onlarla (ve Android
  `CloudModels.kt` ile) uyumlu kalmalı, yalnızca alan eklenir. Yazımlar `updatedBy: "ios"` taşır.
- `Domain/CloudMirror.swift` (saf, test edilir) iki yönlü eşitlemeyi yapar: bir cihazın bir koleksiyondaki ilk
  eşitlemesinde (`cloud_synced_<koleksiyon>`) sunucu görüntüsü beklenir, bulut kazanır ve yalnızca yereldekiler
  yüklenir; sonrasında bulut silmeleri yerele yansır. `Data/CloudSync.swift` Firestore'a bağlar; `FinanceStore`
  her `save()` ve ayar değişikliğinde `cloud?.localChanged()` çağırır.
- Eşitleme düzeltmeleri (Aralık 2026, Android ile aynı): bütçe ve ayarlar alan bazında yazılır (`CloudBudget.patch`,
  `CloudSettings.patch`; bütçe `updateData`), bekleyen yerel düzenleme gelen bulut değeriyle alan bazında birleşir
  (`merged`). Silinen otomatik tekrar kayıtları `autoRecordDismissals` koleksiyonunda da tutulur; otomatik kayıt
  işlemlerin sunucu görüntüsü ve bu liste gelmeden çalışmaz (`FinanceStore.autoRecordReady`). Aynı varlığın iki
  kimliğinde en eski asıl olur (`AssetDedup`), kopyanın alım/satımları asıla taşınır; uygulanamayan kayıt bilinen
  sayılmaz (`MirrorDiff.knownAfterApply`).
- Hesap silme (Ayarlar → Oturum ve veriler → Hesabı sil): yeniden doğrulama (şifre ya da Google), eşitlemeyi
  durdurma, aileden çıkma (`FamilyRepository.leaveAllForAccountDeletion`), `CloudSync.deleteAllUserData`, Firebase kullanıcısını silme, `FinanceStore.deleteLocalData`.
- Aile bütçesi: `Domain/FamilyModels.swift` (saf, test edilir), `Data/FamilyRepository.swift` (`households`,
  `invites`), `Features/Family/FamilyView.swift`. Üyelik güncellemeleri `updateData` + arrayUnion/arrayRemove ile yapılır;
  aile işlemleri `createdBy` taşır, hesap `"family"`, yalnızca yerleşik kategoriler, transfer yok.
  Kaydı yalnızca ekleyen ya da yönetici düzenler/siler (kurallar da böyle). Ailenin ortak dönem başlangıcı
  `households/{hid}.periodStartDay` (1–28, yoksa üyenin kendi günü). Kişisel formdaki "Aileye de ekle" yeni kimlikli kopya yazar.
  Ayrılan/çıkarılan üyenin adı aynı yazımda `formerNames.<uid>` olarak saklanır (en çok 50; hesap silinirken saklanmaz).
  Aile limitlerini yalnızca yönetici yazar. Aile kayıtları yedeğe girmez; Üyeler sekmesindeki "Aile kayıtlarını paylaş" kartından CSV olarak alınır (`FamilyModels.csv`, web ile aynı biçim).
  Telefona kaydetme onaysızdır; Google Drive (`DriveBackup.uploadCsv`, `text/csv`, yedek listesinde görünmez) ve paylaşım sayfası
  Ayarlar → Gizlilik'teki izin (`FamilyRepository.externalShareKey`, cihaza özel, varsayılan kapalı) ve her seferinde onay ister.
- Ortak market fiyatları: `Domain/MarketPrices.swift` (ürün/zincir anahtarı, `ScanCredits.FREE_MONTHLY_SCANS`; saf, test edilir),
  `Domain/ShelfLabelParser.swift`, `Data/MarketPriceRepository.swift` (`prices`, `priceIndex`, `priceClaims`, `labelKeys`,
  `scanCredits`; yazım sırası Flows_Web kurallarına uyar), `Features/MarketPrices/`. Fiş taraması öncesi hak kontrolü
  `MainView.startReceiptScan`; hesap silmede `MarketPriceRepository.deleteUserData` çağrılır.
  Fiyat paylaşım izni ve şehir hesaba bağlıdır (kullanıcının UserDefaults alanı, `AppSettings.load/save(account:)`);
  eski cihaz geneli değer bir kez oturumdaki hesaba taşınır (`AppSettings.migrateAccountKeys`).
- Google ile giriş `AuthManager.signInWithGoogle` (GoogleSignIn + GoogleService-Info.plist'teki iOS istemcisi).
- `Resources/PrivacyInfo.xcprivacy` App Store gizlilik bildirimidir; buluta yeni tür veri yazılırsa App Store Connect'teki
  App Privacy yanıtlarıyla birlikte güncellenir.
- Misafir girişi (Aralık 2026, Android `GuestSession` ile aynı): giriş ekranında yalnızca isimle, hesapsız ve çevrimdışı.
  `Data/GuestSession.swift` (kimlik `"guest"`, verisi kendi UserDefaults/SwiftData dosyasında), `AuthManager.effectiveUserId` /
  `isGuest`. Misafirde bulut eşitlemesi başlamaz; Ayarlar'da yalnızca Hesap bölümü kilitlidir (CSV dışa aktarma ve çıkış açık).
  Hesapla giriş ya da çıkış misafir oturumunu kapatır, misafirin verisi cihazda kalır.
- Bildirim izni açılışta sorulmaz; yalnızca Ayarlar'da bir bildirim açılınca ya da "Bildirim izni kapalı" satırından istenir.
- İlk açılış ülke/para birimi sorusu, bulut ayarının ilk sunucu yanıtından (ya da 5 sn) sonra gösterilir ve bulutta ayar
  olsa da sorulur (`FinanceStore.cloudSettingsSeen`).

## Harcama önerisi kartı

- `Features/Dashboard/SpendingSuggestionCard.swift`: günlük / haftalık / aylık öneri, değişken (tekrarlamayan)
  harcamaların çubuk grafiği ve kesikli öneri çizgisiyle. Kart 5 saniyede bir sağdan sola kendiliğinden kayar
  (sonsuz sayfa; elle kaydırma çalışır, "Hareketi azalt" açıksa durur).
  Kart sade ve küçüktür (Aralık 2026): başlık (sağda sayfa noktaları), altında tutar, 44 pt grafik; açıklama, lejant ve birikim notu
  gösterilmez (açıklama yalnızca VoiceOver ipucu). Üç sayfa aynı boyda kalır.
- Hesap `Domain/SpendingSuggestion.swift` (saf, test edilir; Android `SpendingSuggestions.kt` ile aynı): birikim hedefi
  varsa ve ulaşılmadıysa dönem gelirinin %20'sine kadar (bu dönemki katkılar düşülür, hedefe kalanı aşmaz) birikim
  payı ayrılır, günlük limit kalan tutardan hesaplanır.

- Android eşitlemesi (Aralık 2026): Ayarlar, Hesaplar, Yatırımlar, Aile ve işlem düzenleyici `fullScreenCover` ile tam ekran açılır; sayfalar `GFDetailFrame`/`GFScreenHeader` (Features/Common/ScreenHeader.swift) kullanır, `onBack` verilmezse `dismiss()` kapatır. Düzenleyici kart tabanlıdır (EditorComponents, SubCategoryPickerSheet, RecurringSettingsSheet; tekrar ayarları tekrar kutucuğuna uzun basınca açılır), silme onaysız ve "Geri Al" ile. Ayarlar Android sırasıyla kart listesidir (SettingsComponents, SettingsDialogs). Raporlar grafikleri `ReportChartMath` ile elle çizilir.
