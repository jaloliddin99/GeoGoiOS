import SwiftUI

/// Everything about the tariffs, one page each. Looking at another page changes nothing until it is selected.
struct TariffDetailsView: View {
    @ObservedObject var viewModel: MainViewModel
    let onPromoCode: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var page: Int64?

    var body: some View {
        let tariffs = viewModel.tariff?.tariffs ?? []
        let shown = page ?? viewModel.chosenTariffId ?? 0
        VStack(spacing: 0) {
            SheetGrip()
            ZStack {
                HStack(spacing: 6) {
                    ForEach(tariffs) { tariff in
                        Capsule()
                            .fill(tariff.id == shown ? Look.brand : Look.outline)
                            .frame(width: tariff.id == shown ? 18 : 6, height: 6)
                    }
                }
                .opacity(tariffs.count > 1 ? 1 : 0)
                .animation(.snappy, value: shown)
                .accessibilityHidden(true)
                SheetHeader(title: "") { dismiss() }
            }
            TabView(selection: Binding(get: { shown }, set: { page = $0 })) {
                ForEach(tariffs) { tariff in
                    TariffPage(tariff: tariff, onPromoCode: onPromoCode).tag(tariff.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            PrimaryButton(title: (shown == viewModel.chosenTariffId ? "done" : "select").localize()) {
                if let tariff = tariffs.first(where: { $0.id == shown }) { viewModel.chooseTariff(tariff) }
                dismiss()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
        .presentationDetents([.fraction(0.88)])
        .sheetLook()
    }
}

private struct TariffPage: View {
    let tariff: ServiceTariff
    let onPromoCode: () -> Void

    var body: some View {
        let texts = TariffTexts(tariff.description, lang: DataHolder.lang)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Image(imageNameForType(tariff.icon))
                    .resizable()
                    .scaledToFit()
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 152)
                    .background(Look.surfaceRaised, in: .rect(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        SheetTitle(convertTariff(lang: DataHolder.lang, data: tariff))
                        Spacer()
                        TariffPrice(tariff: tariff)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Look.textPrimary)
                    }
                    if !texts.title.isEmpty { quiet(texts.title) }
                }

                if let surcharge = tariff.surcharge {
                    block("arrow.up.right", fill: Look.brandSoft, tint: Look.onBrandSoft) {
                        bold("\(texts.increaseTitle.isEmpty ? "tariff_increased".localize() : texts.increaseTitle) · +\(RideBill.text(surcharge)) \(getCurrencySymbol())")
                        if !texts.increaseReason.isEmpty { quiet(texts.increaseReason) }
                        if !texts.increaseExplanation.isEmpty { quiet(texts.increaseExplanation) }
                    }
                }

                if !texts.bonus.isEmpty || !texts.cashback.isEmpty {
                    block("gift.fill", fill: Look.surfaceRaised, tint: Look.onBrandSoft) {
                        if !texts.bonus.isEmpty { bold(texts.bonus) }
                        if !texts.cashback.isEmpty { quiet(texts.cashback) }
                    }
                }

                if !texts.features.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        SheetTitle("about_tariff".localize()).padding(.bottom, 4)
                        ForEach(Array(texts.features.enumerated()), id: \.offset) { index, feature in
                            if index > 0 { Hairline() }
                            VStack(alignment: .leading, spacing: 4) {
                                bold(feature.title)
                                if !feature.text.isEmpty { quiet(feature.text) }
                            }
                            .padding(.vertical, 12)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        SheetTitle("discount".localize())
                        quiet("enter_promo_code_if_have".localize())
                    }
                    SoftButton(title: "add_promo_code".localize(), kind: .secondary, action: onPromoCode)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private func block(_ icon: String, fill: Color, tint: Color, @ViewBuilder texts: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(icon: icon, fill: Look.surface, tint: tint)
            VStack(alignment: .leading, spacing: 4, content: texts)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        }
        .padding(12)
        .background(fill, in: .rect(cornerRadius: 16))
    }

    private func bold(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Look.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Look.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
