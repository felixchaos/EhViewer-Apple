//
//  HostsView.swift
//  ehviewer apple
//
//  自定义 Hosts — 对齐 Android HostsActivity
//
//  `EhDNS` 一直有 setUserHost / removeUserHost，但没有界面，也不持久化（重启就没了）。
//  内置 IP 表会过期，被墙或 DNS 污染时用户需要能自己填一条能通的 IP。
//

import SwiftUI
import EhDNS

struct HostsView: View {
    @State private var entries: [HostEntry] = []
    /// The dialog on screen: 添加 host (nil entry) or 编辑 host.
    @State private var editing: HostDialogRequest?

    /// IP → 最近一次探测结果
    @State private var latencies: [String: HostLatency] = [:]

    private func probeAll() async {
        let ips = entries.compactMap { $0.ips.first }
        guard !ips.isEmpty else { return }
        latencies = await HostLatencyProbe.shared.measureAll(ips: ips)
    }

    /// activity_hosts.xml: the host list (item_hosts.xml rows), the centred `hosts.txt` tip
    /// when it is empty, and the FAB that adds one. A tap on a row edits it.
    var body: some View {
        ZStack {
            if entries.isEmpty {
                Text("hosts.txt")
                    .font(.system(size: 24))
                    .foregroundStyle(EhColor.textSecondary)
                    .accessibilityIdentifier("hosts-tip")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in row(entry) }
                    }
                    .padding(.bottom, EhFabMetrics.contentClearance)
                }
                .refreshable { await probeAll() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            EhFabLayout(isExpanded: .constant(false), items: [],
                        primaryAction: { editing = HostDialogRequest(entry: nil) },
                        primaryLabel: "添加 host", identifierPrefix: "hosts-fab")
        }
        .background(EhColor.windowBackground)
        .task(id: entries) { await probeAll() }
        // HostsActivity's Toolbar: no menu (its add action is the FAB).
        .ehPushedPageHeader("自定义 hosts.txt")
        .onAppear { reload() }
        .ehWindowOverlay(isPresented: editing != nil) {
            if let request = editing {
                HostDialog(entry: request.entry, onClose: {
                    editing = nil
                    reload()
                })
            }
        }
    }

    /// item_hosts.xml: padded keyline / 8, the host in `textColorPrimary` over its IP 8 below.
    private func row(_ entry: HostEntry) -> some View {
        Button { editing = HostDialogRequest(entry: entry) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.host)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textPrimary)
                HStack(spacing: 8) {
                    Text(entry.ips.joined(separator: ", "))
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.textSecondary)
                    // How the first IP answers (iOS addition): a dead record no longer looks
                    // like a working one.
                    if let ip = entry.ips.first, let latency = latencies[ip] {
                        Text(latency.milliseconds.map { "\($0) ms" } ?? "不可达")
                            .font(.system(size: 12))
                            .foregroundStyle(latency.grade == .unreachable ? EhColor.danger : EhColor.textSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .ehPreferenceInset(.horizontal)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(EhPreferenceRowButtonStyle())
        .accessibilityIdentifier("hosts-row-\(entry.host)")
    }

    private func reload() {
        entries = EhDNS.shared.allUserHosts()
            .map { HostEntry(host: $0.key, ips: $0.value) }
            .sorted { $0.host < $1.host }
    }
}

private struct HostDialogRequest: Identifiable {
    let id = UUID()
    let entry: HostEntry?
}

/// HostsActivity.AddDialog / EditDialog (dialog_hosts.xml): Host and IP fields. 添加 / 确认
/// keep the dialog open to show 无效的 host / 无效的 IP under a field; 编辑 host also deletes.
private struct HostDialog: View {
    let entry: HostEntry?
    let onClose: () -> Void
    @State private var host = ""
    @State private var ips = ""
    @State private var hostError: String?
    @State private var ipError: String?
    @FocusState private var hostFocused: Bool
    @FocusState private var ipFocused: Bool

    init(entry: HostEntry?, onClose: @escaping () -> Void) {
        self.entry = entry
        self.onClose = onClose
        _host = State(initialValue: entry?.host ?? "")
        _ips = State(initialValue: entry?.ips.joined(separator: ", ") ?? "")
    }

    private var buttons: [EhDialogButton] {
        if let entry {
            return [
                EhDialogButton("删除", identifier: "hosts-edit-delete") {
                    EhDNS.shared.removeUserHost(entry.host)
                    onClose()
                },
                EhDialogButton("确认", identifier: "hosts-edit-confirm", dismisses: false) { save() },
            ]
        }
        return [EhDialogButton("添加", identifier: "hosts-add-confirm", dismisses: false) { save() }]
    }

    var body: some View {
        EhAlertDialog(title: entry == nil ? "添加 host" : "编辑 host",
                      identifier: entry == nil ? "hosts-add-dialog" : "hosts-edit-dialog",
                      buttons: buttons, onCancel: onClose) {
            VStack(spacing: 8) {
                EhDialogTextField(hint: "Host", text: $host, error: hostError,
                                  identifier: "hosts-add-host", focused: $hostFocused,
                                  onSubmit: { ipFocused = true })
                    // EditDialog keeps the host fixed; only its IP changes.
                    .disabled(entry != nil)
                EhDialogTextField(hint: "IP", text: $ips, error: ipError,
                                  identifier: "hosts-add-ip", focused: $ipFocused, onSubmit: save)
            }
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.bottom, 8)
        }
        .onAppear {
            if entry == nil { hostFocused = true } else { ipFocused = true }
        }
    }

    private func save() {
        let name = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Several IPs may be given, separated by commas or spaces.
        let addresses = ips
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        hostError = name.isEmpty ? "无效的 host" : nil
        ipError = addresses.isEmpty ? "无效的 IP" : nil
        guard hostError == nil, ipError == nil else { return }
        EhDNS.shared.setUserHost(name, ips: addresses)
        onClose()
    }
}

struct HostEntry: Identifiable, Hashable {
    let host: String
    let ips: [String]
    var id: String { host }
}
