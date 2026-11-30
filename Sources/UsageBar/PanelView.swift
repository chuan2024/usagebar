import SwiftUI

final class UIState: ObservableObject {
    @Published var couponsOpen = false
    @Published var newCouponDate = Date().addingTimeInterval(7 * 86400)
}

// ── Panel: one row per provider with small rings ──
struct PanelView: View {
    @ObservedObject var model: Model
    @ObservedObject var ui: UIState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let providers = model.usage?.providers, !providers.isEmpty {
                ForEach(Array(providers.enumerated()), id: \.element.id) { idx, p in
                    if idx > 0 { Divider().padding(.vertical, 4) }
                    if p.error != nil, (p.items ?? []).isEmpty {
                        ExpiredRow(p: p)
                    } else {
                        ProviderRow(model: model, ui: ui, p: p)
                    }
                }
            } else {
                Text(model.refreshing ? "Fetching data for the first time…" : "No data yet. Click \"Refresh now\".")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 12)
            }

            if let e = model.lastError {
                Text("Data script failed: \(e)").font(.system(size: 11)).foregroundStyle(.red).padding(.top, 6)
            }

            Divider().padding(.vertical, 8)
            HStack(spacing: 10) {
                Button { model.refresh(force: true) } label: {
                    Label(model.refreshing ? "Refreshing…" : "Refresh now", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless).font(.system(size: 12))
                .disabled(model.refreshing)
                .help("Usage refreshes automatically every 5 minutes; click to fetch now")
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless).font(.system(size: 12))
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}

/// A provider with no data (e.g. login expired): collapsed to one gray line + re-login button
struct ExpiredRow: View {
    let p: Provider

    var body: some View {
        HStack(spacing: 6) {
            Text(p.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            Text("\((p.account ?? "").isEmpty ? "" : p.account! + " ")\(short)")
                .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                .help(p.error ?? "")
            Spacer()
            if p.id.hasPrefix("claude") {
                Button("Log in again") { Model.relogin() }
                    .buttonStyle(.borderless).font(.system(size: 11))
                    .help("Opens Terminal and runs `claude` (use /login if needed)")
            }
        }
    }

    private var short: String {
        let e = p.error ?? ""
        if e.localizedCaseInsensitiveContains("expired") { return "login expired" }
        return e.count > 28 ? String(e.prefix(28)) + "…" : e
    }
}

/// One row per provider: name / account on the left, small rings on the right (hover for full countdown)
struct ProviderRow: View {
    @ObservedObject var model: Model
    @ObservedObject var ui: UIState
    let p: Provider

    var body: some View {
        let stale = model.isStale(p)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Button { Model.openApp(p) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            Text(p.name).font(.system(size: 12.5, weight: .bold)).lineLimit(1)
                            if Model.appURL(p) != nil {
                                Image(systemName: "arrow.up.forward.app").font(.system(size: 9)).foregroundStyle(.secondary)
                            }
                        }
                        Text(meta(stale: stale)).font(.system(size: 10.5))
                            .foregroundStyle(stale ? .orange : .secondary).lineLimit(1)
                    }
                    .frame(width: 92, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(Model.appURL(p) == nil)
                .help(p.cached == true ? (p.note ?? "Not signed in") : (Model.appURL(p) != nil ? "Open \(p.name) (updated \(model.ago(p.fetched)))" : model.ago(p.fetched)))

                if let e = p.error, (p.items ?? []).isEmpty {
                    Text(e).font(.system(size: 11)).foregroundStyle(.orange)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(p.items ?? []) { i in
                        MiniGauge(value: model.remaining(i), level: model.level(i, in: p),
                                  caption: caption(i))
                            .help("\(i.label): \(model.remaining(i))% left" +
                                  (i.resets_at > model.nowTs ? ", resets in \(model.countdown(i.resets_at)) (\(Model.date(i.resets_at)))" : ", already reset"))
                    }
                    if p.id == "codex", let cs = p.coupons {
                        Button { ui.couponsOpen.toggle() } label: { couponMini(cs) }
                            .buttonStyle(.plain)
                            .help("Click to see each reset credit's expiry date")
                    }
                }
                Spacer(minLength: 0)
            }
            if p.id == "codex", ui.couponsOpen {
                CouponList(model: model, ui: ui, coupons: p.coupons ?? [], manual: p.coupons_source == "manual")
            }
        }
    }

    private func short(_ label: String) -> String {
        switch label {
        case "Claude/GPT": return "Other"
        default: return label
        }
    }

    private func caption(_ i: UsageItem) -> String {
        // Only the 5h / 7d windows get a countdown; Antigravity's Gemini / Other just show the name (not enough width)
        guard i.resets_at > model.nowTs, i.label == "5h" || i.label == "7d" else { return short(i.label) }
        let s = i.resets_at - model.nowTs
        let t = s < 86400 ? model.countdown(i.resets_at) : "\(s / 86400)d"
        return "\(short(i.label)) \(t)"
    }

    private func meta(stale: Bool) -> String {
        let acct = (p.account ?? "").isEmpty ? "" : p.account!
        if p.cached == true { return (acct.isEmpty ? "" : acct + " · ") + "signed out" }
        if stale && p.fetched != nil { return (acct.isEmpty ? "" : acct + " · ") + "stale" }
        return acct.isEmpty ? model.ago(p.fetched) : acct
    }

    @ViewBuilder private func couponMini(_ cs: [Coupon]) -> some View {
        let next = cs.first
        let soon = next.map(model.expiresSoon) ?? false
        VStack(spacing: 2) {
            ZStack {
                Circle().stroke(Color.orange.opacity(cs.isEmpty ? 0.25 : 1), lineWidth: 4)
                Text("\(cs.count)").font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            }
            .frame(width: 34, height: 34)
            HStack(spacing: 1) {
                Text(next.map { Model.date($0.expires_at, "MM/dd") } ?? "none")
                Image(systemName: ui.couponsOpen ? "chevron.up" : "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(soon ? .orange : .secondary)
        }
        .frame(width: 54)
        .contentShape(Rectangle())
    }
}

/// Small ring (34 pt): remaining % inside, abbreviated countdown below
struct MiniGauge: View {
    let value: Int
    let level: Level
    let caption: String

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: CGFloat(value) / 100)
                    .stroke(level.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(value)").font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(level == .stale ? .secondary : .primary)
            }
            .frame(width: 34, height: 34)
            Text(caption).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 54)
    }
}

/// Expanded reset-credit list: one line per coupon with its expiry; manual mode allows add / remove
struct CouponList: View {
    @ObservedObject var model: Model
    @ObservedObject var ui: UIState
    let coupons: [Coupon]
    let manual: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if coupons.isEmpty {
                Text("No reset credits right now").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            ForEach(Array(coupons.enumerated()), id: \.element.id) { n, c in
                HStack(spacing: 6) {
                    Text("#\(n + 1)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    Text("expires \(Model.date(c.expires_at, "yyyy/MM/dd HH:mm"))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(model.expiresSoon(c) ? .orange : .primary)
                    Spacer()
                    Text("\(model.countdown(c.expires_at)) left").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    if manual {
                        Button { model.removeCoupon(c) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).font(.system(size: 11))
                    }
                }
            }
            if manual {
                HStack(spacing: 6) {
                    DatePicker("", selection: $ui.newCouponDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden().controlSize(.small)
                    Button("+ Add") { model.addCoupon(ui.newCouponDate) }
                        .buttonStyle(.borderless).font(.system(size: 12))
                }
                Text("Couldn't fetch automatically; showing manually entered credits").font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                Text("Read automatically from your Codex account").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
}
