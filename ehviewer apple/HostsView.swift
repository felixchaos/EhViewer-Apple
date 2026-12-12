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
    @State private var showAdd = false

    /// IP → 最近一次探测结果
    @State private var latencies: [String: HostLatency] = [:]
    @State private var isProbing = false

    @ViewBuilder
    private func latencyBadge(for ip: String?) -> some View {
        if let ip, let latency = latencies[ip] {
            HStack(spacing: 5) {
                Circle()
                    .fill(color(for: latency.grade))
                    .frame(width: 7, height: 7)
                Text(latency.milliseconds.map { "\($0) ms" } ?? "不可达")
                    .font(EhFont.mono(11))
                    .foregroundStyle(EhColor.textSecondary)
            }
        } else if isProbing {
            ProgressView().controlSize(.mini)
        } else {
            Color.clear.frame(width: 0, height: 0)
        }
    }

    private func color(for grade: HostLatency.Grade) -> EhRole {
        switch grade {
        case .good:        return EhColor.success
        case .fair:        return EhColor.warning
        case .poor:        return EhColor.warning
        case .unreachable: return EhColor.danger
        }
    }

    private func probeAll() async {
        let ips = entries.compactMap { $0.ips.first }
        guard !ips.isEmpty else { return }
        isProbing = true
        latencies = await HostLatencyProbe.shared.measureAll(ips: ips)
        isProbing = false
    }

    var body: some View {
        Form {
            Section {
                if entries.isEmpty {
                    Text("无自定义记录")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries) { entry in
                        HStack(spacing: EhSpacing.row) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.host)
                                    .font(.system(size: 14, design: .monospaced))
                                    .foregroundStyle(EhColor.textPrimary)
                                Text(entry.ips.joined(separator: ", "))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(EhColor.textSecondary)
                            }
                            Spacer(minLength: 8)
                            // 一条早已失效的记录和一条正常记录此前长得一模一样，
                            // 用户只能靠「打不开」反推。这里把可达性直接标出来。
                            latencyBadge(for: entry.ips.first)
                        }
                    }
                    .onDelete { indexSet in
                        for index in indexSet {
                            EhDNS.shared.removeUserHost(entries[index].host)
                        }
                        reload()
                    }
                }
            } header: {
                Text("自定义记录")
            } footer: {
                Text("自定义记录优先于内置 IP 表。左滑可删除。")
            }

            Section {
                Button {
                    showAdd = true
                } label: {
                    Label("添加 host", systemImage: "plus")
                }

                if !entries.isEmpty {
                    Button(role: .destructive) {
                        EhDNS.shared.clearUserHosts()
                        reload()
                    } label: {
                        Text("清空全部")
                    }
                }
            }
        }
        .navigationTitle("自定义 hosts.txt")
        .task { await probeAll() }
        .refreshable { await probeAll() }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { reload() }
        .ehWindowOverlay(isPresented: showAdd) {
            AddHostDialog(onClose: {
                showAdd = false
                reload()
            })
        }
    }

    private func reload() {
        entries = EhDNS.shared.allUserHosts()
            .map { HostEntry(host: $0.key, ips: $0.value) }
            .sorted { $0.host < $1.host }
    }
}

/// HostsActivity.AddDialog: 添加 host over dialog_hosts.xml's Host and IP fields; 添加
/// keeps the dialog open to show 无效的 host / 无效的 IP under the field.
private struct AddHostDialog: View {
    let onClose: () -> Void
    @State private var host = ""
    @State private var ips = ""
    @State private var hostError: String?
    @State private var ipError: String?
    @FocusState private var hostFocused: Bool
    @FocusState private var ipFocused: Bool

    var body: some View {
        EhAlertDialog(title: "添加 host", identifier: "hosts-add-dialog",
                      buttons: [EhDialogButton("添加", identifier: "hosts-add-confirm", dismisses: false) { add() }],
                      onCancel: onClose) {
            VStack(spacing: 8) {
                EhDialogTextField(hint: "Host", text: $host, error: hostError,
                                  identifier: "hosts-add-host", focused: $hostFocused,
                                  onSubmit: { ipFocused = true })
                EhDialogTextField(hint: "IP", text: $ips, error: ipError,
                                  identifier: "hosts-add-ip", focused: $ipFocused, onSubmit: add)
            }
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.bottom, 8)
        }
        .onAppear { hostFocused = true }
    }

    private func add() {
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
