# CLAUDE.md

GoFlows iOS: Android uygulamasının (Phantom25867/Flows_Android, Kotlin/Compose) SwiftUI karşılığı.
Hedef iOS 17+, SwiftData, Firebase Auth + Firestore (SPM). Proje `project.yml` ile XcodeGen'den üretilir.

## Kurallar

- Uygulamanın adı **Flows** (Aralık 2026). Kullanıcıya görünen her yerde "Flows" yazılır; Android tsv'leri
  eşitlenirken metinlerdeki "GoFlows" → "Flows" yapılır. Bundle ID (`com.gokhan.goflows`), Xcode target/klasör adları,
  Drive klasörü `GoFlows` ve yedek dosya adları (Android ile ortak) değişmez.

- Kullanıcıyla Türkçe konuş. Kod yorumları Türkçe.
- Kullanıcıya görünen metin kodda sabit yazılmaz: `tools/i18n/<dil>.tsv` (10 dil) + `python3 tools/i18n/generate_ios.py`.
  Android ile ortak anahtarlar korunur; iOS'a özgü yeni anahtarlar `ios_` önekiyle eklenir. Belirteçler `%1$s`
  biçimindedir ve iOS'ta `%1$@` olur; `L()` tüm argümanları metne çevirir.
- Davranış Android ile eşleşmeli: bir hesabı (bütçe özeti, yaklaşan ödemeler, bakiyeler, kur çevirisi)
  değiştirmeden önce Android'deki karşılığına bak. Transferler hiçbir zaman gelir/gider sayılmaz.
- Her kayıt kendi `currencyCode`'unda saklanır; toplamlar `FinanceStore.displayTransactions` ile ana birime
  çevrilir. Yazma yolları gösterim kopyasını değil `store.original(of:)` ile özgün kaydı kullanır.
- `GoFlows/Domain` saf Swift kalır (SwiftUI/SwiftData/Firebase yok) ki Linux'ta da `swift test` ile test edilebilsin.
- Mac yoksa derleme doğrulaması GitHub Actions (`.github/workflows/ios.yml`) ile yapılır.
