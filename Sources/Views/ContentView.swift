import SwiftUI

struct ContentView: View {
    @StateObject private var vm = AudioShareViewModel()
    @State private var showLogs = false
    @FocusState private var isInputFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    statusHeader
                    connectionCard
                    playButtonSection
                    cellularProxyCard
                    audioControlsCard
                    equalizerCard
                    if showLogs {
                        logsCard
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Audio Share")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    AudioRoutePicker()
                        .frame(width: 28, height: 28)
                    Button {
                        withAnimation { showLogs.toggle() }
                    } label: {
                        Image(systemName: showLogs ? "terminal.fill" : "terminal")
                    }
                    .accessibilityLabel("Toggle Logs")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isInputFocused = false }
                }
            }
        }
    }

    private var statusHeader: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.state.badgeTitle)
                    .font(.headline)
                Text(vm.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var statusColor: Color {
        switch vm.state {
        case .disconnected: return .gray
        case .connecting: return .orange
        case .streaming: return .green
        case .retrying: return .yellow
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("PC Server Address")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    isInputFocused = false
                    vm.scanLAN()
                } label: {
                    HStack(spacing: 5) {
                        if vm.isScanningLAN {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "dot.radiowaves.left.and.right")
                        }
                        Text(vm.isScanningLAN ? "Scanning…" : "Scan LAN")
                    }
                    .font(.caption.weight(.semibold))
                }
                .disabled(vm.isScanningLAN || vm.state.isActive)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Host IP").font(.caption).foregroundStyle(.secondary)
                    TextField("192.168.1.105", text: $vm.host)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .focused($isInputFocused)
                        .disabled(vm.state.isActive)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Port").font(.caption).foregroundStyle(.secondary)
                    TextField("65530", text: $vm.portText)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .focused($isInputFocused)
                        .disabled(vm.state.isActive)
                }
            }

            if !vm.discoveredServers.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(vm.discoveredServers) { server in
                        Button {
                            vm.selectDiscoveredServer(server)
                        } label: {
                            HStack {
                                Image(systemName: "desktopcomputer")
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(server.host):\(server.port)")
                                        .font(.subheadline.monospacedDigit().weight(.medium))
                                    Text(server.format.summaryText)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("Connect")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if let msg = vm.scanMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let fmt = vm.activeFormat {
                Divider()
                HStack {
                    Label(fmt.summaryText, systemImage: "waveform")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                HStack(spacing: 16) {
                    Label(String(format: "%.0f kbps", vm.kbps), systemImage: "arrow.down.circle")
                    Label(String(format: "%.0f ms buf", vm.bufferFillMs), systemImage: "gauge.with.needle")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var playButtonSection: some View {
        Button {
            isInputFocused = false
            vm.togglePlayback()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: vm.state.isActive ? "stop.fill" : "play.fill")
                    .font(.title2)
                Text(vm.state.isActive ? "Stop Listening" : "Start Listening")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(vm.state.isActive ? Color.red : Color.accentColor, in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private var cellularProxyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Share 5G Proxy to PC", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Circle()
                    .fill(vm.isProxyRunning ? Color.green : Color.gray.opacity(0.5))
                    .frame(width: 10, height: 10)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("iPhone Proxy Address")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(vm.localWiFiIP):\(vm.proxyPortText)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .textSelection(.enabled)
                }
                Spacer()
                TextField("8080", text: $vm.proxyPortText)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .focused($isInputFocused)
                    .disabled(vm.isProxyRunning)
            }

            Button {
                isInputFocused = false
                vm.toggleProxy()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: vm.isProxyRunning ? "stop.circle.fill" : "bolt.fill")
                    Text(vm.isProxyRunning ? "Stop 5G Proxy" : "Start 5G Proxy")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(vm.isProxyRunning ? Color.orange : Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(vm.isProxyRunning ? .white : Color.accentColor)
            }
            .buttonStyle(.plain)

            if vm.isProxyRunning {
                HStack(spacing: 14) {
                    Label("\(vm.proxyActiveConns) conn", systemImage: "link")
                    Label(String(format: "%.1f Mbps", vm.proxySpeedMbps), systemImage: "speedometer")
                    Label(String(format: "%.1f MB", vm.proxyTotalMB), systemImage: "arrow.up.arrow.down")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Text("Set this IP & Port in Windows Settings → Network & internet → Proxy. Forces traffic over 5G/4G; stays alive in background while Audio Share is active.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var audioControlsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Audio & Latency")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("App Volume", systemImage: "speaker.wave.2")
                    Spacer()
                    Text("\(Int(vm.volume * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $vm.volume, in: 0...1)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("Loudness Boost", systemImage: "speaker.plus")
                    Spacer()
                    Text(String(format: "+%.0f dB", vm.boostDB))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $vm.boostDB, in: 0...18, step: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("Target Buffer", systemImage: "timer")
                    Spacer()
                    Text(String(format: "%.0f ms", vm.targetBufferMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $vm.targetBufferMs, in: 20...150, step: 5)
            }

            Toggle("Auto-Reconnect on Drop", isOn: $vm.autoReconnect)
            Toggle("Keep Screen Awake", isOn: $vm.keepScreenAwake)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var equalizerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $vm.eqEnabled) {
                Label("5-Band Equalizer", systemImage: "slider.vertical.3")
                    .font(.subheadline.weight(.semibold))
            }

            if vm.eqEnabled {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EQPreset.all) { preset in
                            Button(preset.name) {
                                vm.applyEQPreset(preset)
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                        }
                    }
                }

                VStack(spacing: 10) {
                    ForEach(0..<5, id: \.self) { idx in
                        let binding = vm.eqBinding(for: idx)
                        HStack(spacing: 10) {
                            Text(AudioStreamEngine.eqLabels[idx])
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)
                            Slider(value: binding, in: -12...12, step: 1)
                            Text(String(format: "%+.0f dB", binding.wrappedValue))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 46, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connection Log")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if vm.logs.isEmpty {
                Text("No events yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(vm.logs.prefix(12)) { entry in
                    Text(entry.text)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
