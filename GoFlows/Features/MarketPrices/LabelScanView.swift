import PhotosUI
import SwiftUI
import UIKit

/// Raf etiketi ekleme: fiş kamerası ve Vision okumasıyla etiketi okur, kullanıcı adı/fiyatı düzeltip
/// marketi seçer ve "Paylaş" ile ortak listeye ekler. Kurallar izin verirse 1 fiş tarama hakkı kazanılır.
struct LabelScanView: View {
    let store: FinanceStore

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var parsed = false
    @State private var reading = false
    @State private var productName = ""
    @State private var priceText = ""
    @State private var chainChoice: String
    @State private var otherName: String
    @State private var sharing = false
    @State private var showCamera = false
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var errorMessage: String?
    @State private var outcome: MarketPrices.LabelOutcome?
    @FocusState private var priceFocused: Bool

    init(store: FinanceStore) {
        self.store = store
        let prefs = store.prefs
        let saved = prefs.string(forKey: MarketPriceRepository.lastChainKey)
        let valid = saved == MarketPriceRepository.otherChoice || MarketPrices.turkishChains.contains { $0.id == saved }
        _chainChoice = State(initialValue: valid ? (saved ?? "") : (MarketPrices.turkishChains.first?.id ?? ""))
        _otherName = State(initialValue: prefs.string(forKey: MarketPriceRepository.lastOtherNameKey) ?? "")
    }

    private var isOther: Bool { chainChoice == MarketPriceRepository.otherChoice }

    /// Bilinen zincirlerde etiket fiyatı TL'dir; "Diğer" markette ana para birimi kullanılır.
    private var currency: AppCurrency {
        isOther ? store.mainCurrency : (AppCurrency.fromCode("TRY") ?? store.mainCurrency)
    }

    private var priceValue: Double? {
        Money.parseInput(priceText).map { MarketPrices.roundedPrice($0) }.flatMap { MarketPrices.isValidPrice($0) ? $0 : nil }
    }

    private var canShare: Bool {
        parsed && !sharing && priceValue != nil
            && !productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!isOther || !otherName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 180)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Button {
                        if DocumentCameraView.isSupported {
                            showCamera = true
                        } else {
                            errorMessage = L("kamera_kullanilamiyor")
                        }
                    } label: {
                        Label(L("ios_label_take_photo"), systemImage: "camera.viewfinder")
                    }
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label(L("galeriden_sec"), systemImage: "photo.on.rectangle")
                    }
                } footer: {
                    Text(L("label_scan_hint"))
                }
                .disabled(reading || sharing)

                if parsed {
                    Section(L("label_product")) {
                        TextField(L("label_product"), text: $productName, axis: .vertical)
                            .lineLimit(1...3)
                    }

                    Section(L("label_price")) {
                        HStack {
                            TextField(L("label_price"), text: $priceText)
                                .keyboardType(.decimalPad)
                                .focused($priceFocused)
                                .onChange(of: priceFocused) { _, focused in
                                    if !focused { formatPriceText() }
                                }
                            Text(currency.symbol).foregroundStyle(GFColor.textSecondary)
                        }
                    }

                    Section(L("label_store")) {
                        Picker(L("label_store"), selection: $chainChoice) {
                            ForEach(MarketPrices.turkishChains) { chain in
                                Text(chain.name).tag(chain.id)
                            }
                            Text(L("label_store_other")).tag(MarketPriceRepository.otherChoice)
                        }
                        .pickerStyle(.navigationLink)
                        if isOther {
                            TextField(L("label_store_other_name"), text: $otherName)
                                .textInputAutocapitalization(.words)
                        }
                    }

                    Section {
                        Button {
                            share()
                        } label: {
                            HStack {
                                Spacer()
                                if sharing {
                                    ProgressView().tint(GFColor.onAccent)
                                } else {
                                    Text(L("label_share")).font(.headline)
                                }
                                Spacer()
                            }
                            .foregroundStyle(GFColor.onAccent)
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(canShare ? GFColor.accent : GFColor.accent.opacity(0.4))
                        .disabled(!canShare)
                    }
                }
            }
            .navigationTitle(L("label_scan_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
            }
            .overlay {
                if reading {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView().tint(GFColor.accent).controlSize(.large)
                            Text(L("ios_label_reading")).foregroundStyle(GFColor.textPrimary)
                        }
                        .padding(24)
                        .background(GFColor.background, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
            }
        }
        .interactiveDismissDisabled(sharing)
        .fullScreenCover(isPresented: $showCamera) {
            DocumentCameraView(onScan: { scanned in
                showCamera = false
                read(scanned)
            }, onCancel: { showCamera = false })
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            reading = true
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                if let data, let picked = UIImage(data: data) {
                    read(picked)
                } else {
                    reading = false
                    errorMessage = L("secilen_fotograf_okunamadi")
                }
            }
        }
        .alert(errorMessage ?? "", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(L("tamam"), role: .cancel) {}
        }
        .alert(outcome.map { L($0.messageKey) } ?? "",
               isPresented: Binding(get: { outcome != nil }, set: { if !$0 { finishShare() } })) {
            Button(L("tamam"), role: .cancel) {}
        }
    }

    /// Etiket fotoğrafını okur; fiyat bulunamazsa "Etiket okunamadı" (form açılmaz, paylaşım yok).
    private func read(_ picked: UIImage) {
        reading = true
        Task {
            let lines = await ReceiptRecognizer.lines(in: picked, country: store.country, currencyCode: store.mainCurrency.code)
            let label = ShelfLabelParser.parse(lines)
            reading = false
            image = picked
            guard let label else {
                parsed = false
                errorMessage = L("label_unreadable")
                return
            }
            productName = label.productName
            priceText = Money.moneyInputText(label.price, currency: currency)
            parsed = true
        }
    }

    /// Alan bırakılınca fiyatı "32,50" biçimine getirir.
    private func formatPriceText() {
        guard let value = Money.parseInput(priceText) else { return }
        priceText = Money.moneyInputText(MarketPrices.roundedPrice(value), currency: currency)
    }

    private func share() {
        guard canShare, let price = priceValue else { return }
        let name = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        let other = otherName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Son seçilen market bir sonraki etikette hazır gelir.
        store.prefs.set(chainChoice, forKey: MarketPriceRepository.lastChainKey)
        if isOther { store.prefs.set(other, forKey: MarketPriceRepository.lastOtherNameKey) }
        sharing = true
        Task {
            let result = await store.marketPrices.shareLabel(
                productName: name, price: price,
                chainId: isOther ? nil : chainChoice,
                storeName: isOther ? other : nil,
                currency: currency.code,
                city: store.settings.city)
            sharing = false
            outcome = result
        }
    }

    /// Sonuç penceresi kapanınca: başarılıysa kart yenilenir ve sayfa kapanır; hata olursa form kalır.
    private func finishShare() {
        let finished = outcome.map { $0 != .failed } ?? false
        outcome = nil
        guard finished else { return }
        Task { await store.marketPrices.refreshCard(force: true) }
        dismiss()
    }
}
