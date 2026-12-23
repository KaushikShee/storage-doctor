import DevStorageCore
import SwiftUI

struct XcodeView: View {
    @Environment(AppModel.self) private var model
    @State private var picked = ItemGroup.derivedData

    private static let groups: [(ItemGroup, String)] = [
        (.derivedData, "Derived data"), (.simulators, "Simulators"), (.runtimes, "Runtimes"),
        (.deviceSupport, "Device support"), (.archives, "Archives, exports"),
    ]

    var body: some View {
        let present = Self.groups.filter { !model.items(in: $0.0).isEmpty }
        let current = present.contains { $0.0 == picked } ? picked : present.first?.0 ?? .derivedData
        Page(title: "Xcode, " + Format.size(model.total(.xcode)), text: "Nearly all of it sits in a Library folder that Finder hides.") {
            if present.isEmpty {
                EmptyNotice(title: "No Xcode data found", text: "Either Xcode hasn’t built anything here, or this place was left out of the scan.")
            } else {
                KindTabs(label: "Kind of Xcode data", kinds: present.map { ($0.0, $0.1) }, selection: Binding(get: { current }, set: { picked = $0 }))
                    .frame(maxWidth: CGFloat(present.count) * 172)
                HStack(alignment: .top, spacing: 40) {
                    orb(current)
                    list(current)
                }
            }
        }
    }

    private func orb(_ group: ItemGroup) -> some View {
        let items = model.items(in: group), bytes = items.totalBytes
        let safety: Safety = group == .derivedData || group == .deviceSupport ? .rebuilds : .yours
        let parts = Format.parts(bytes)
        let largest = Self.groups.map { model.items(in: $0.0).totalBytes }.max() ?? 1
        let name = Self.groups.first { $0.0 == group }?.1.lowercased().replacingOccurrences(of: ", ", with: " and ") ?? ""
        return WaterOrb(level: 0.24 + 0.50 * Double(bytes) / Double(max(1, largest)), color: safety.water) {
            VStack(spacing: 8) {
                Text(parts.number).font(Theme.display(70, .bold)).tracking(-3).monospacedDigit().contentTransition(.numericText())
                Text("\(parts.unit) of \(name)").font(.system(size: 17, weight: .bold))
                Text("\(safety.title). \(note(group))").font(.system(size: 14, weight: .semibold)).frame(maxWidth: 230).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 70)
            .minimumScaleFactor(0.6)
        }
        .frame(minWidth: 280, maxWidth: 430)
        .padding(.leading, 20)
        .padding(.bottom, Clearance.dock)
        .animation(.spring(duration: 0.8), value: group)
        .accessibilityElement(children: .combine)
    }

    private func note(_ group: ItemGroup) -> String {
        switch group {
        case .derivedData: "Your next build just takes longer."
        case .simulators: "Installed apps and test data go too."
        case .runtimes: "Xcode downloads them again when you need them."
        case .deviceSupport: "Copied again when you plug in."
        default: "You need these to read crash reports."
        }
    }

    private func list(_ group: ItemGroup) -> some View {
        let items = model.items(in: group), largest = Double(max(1, items.first?.bytes ?? 1))
        return ScrollView {
            GlassGroup {
                LazyVStack(spacing: 12) {
                    ForEach(items) { item in
                        HStack(spacing: 20) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.system(size: 16, weight: .bold)).lineLimit(1).truncationMode(.middle).help(item.name)
                                Text(meta(item)).fontWeight(.medium).lineLimit(1)
                            }
                            .frame(width: 190, alignment: .leading)
                            Tube(fraction: Double(item.bytes) / largest, colors: item.safety.tube)
                            SizeText(bytes: item.bytes, size: 18).frame(width: 92, alignment: .trailing)
                            PickSwitch(item: item)
                        }
                        .padding(.leading, 26)
                        .padding(.trailing, 20)
                        .frame(height: 78)
                        .glass(.capsule)
                        .itemActions(item, radius: 39)
                    }
                }
            }
            .padding(4)
            .padding(.bottom, Clearance.dock)
            .id(group)
            .transition(.opacity)
        }
        .scrollClipDisabled()
        .scrollIndicators(.never)
        .itemKeys(items)
    }

    private func meta(_ item: StorageItem) -> String {
        switch item.group {
        case .derivedData: item.lastUsed == nil ? "Shared by every project" : "Built " + Format.age(item.lastUsed).lowercased()
        case .deviceSupport: "Changed " + Format.age(item.lastUsed).lowercased()
        case .runtimes: item.lastUsed == nil ? item.detail : "Used " + Format.age(item.lastUsed).lowercased()
        default: item.detail
        }
    }
}
