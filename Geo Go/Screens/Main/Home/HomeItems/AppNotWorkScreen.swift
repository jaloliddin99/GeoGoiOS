import SwiftUI

/// Says that there are no cars where the pin is. The map stays free, so that another place can be chosen.
struct AppNotWorkScreen: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.status == 0 { MapTopBar(viewModel: viewModel) }
            Spacer()
            HStack {
                if viewModel.status == 1 {
                    CircleButton(icon: "chevron.left", label: "back".localize(), action: viewModel.leaveOrderForm)
                }
                Spacer()
                LocationButton(viewModel: viewModel)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            HStack(spacing: 12) {
                IconTile(icon: "mappin.slash", size: 44, fill: Look.dangerSoft, tint: Look.danger)
                Text("area_not_served".localize())
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Look.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
            .mapPanel(height: $viewModel.panelHeight)
        }
    }
}
