import SwiftUI
import PhotosUI
import WebKit
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var api = CubicAPI()
    @StateObject private var theme = ThemeManager()
    @State private var selectedTab: Int = 0
    @State private var showRingMenu: Bool = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TabView(selection: $selectedTab) {
                GamesView(api: api, theme: theme)
                    .tabItem { Label("模擬器 ROM", systemImage: "gamecontroller.fill") }
                    .tag(0)

                GamepadView(api: api, theme: theme)
                    .tabItem { Label("無線手把", systemImage: "dpad.fill") }
                    .tag(1)

                VideoUploadView(api: api, theme: theme)
                    .tabItem { Label("影片投屏", systemImage: "film.fill") }
                    .tag(2)

                SettingsView(api: api, theme: theme)
                    .tabItem { Label("連線設定", systemImage: "wifi") }
                    .tag(3)
            }
            .tint(theme.current.accentColor)
            .preferredColorScheme(theme.current.isDark ? .dark : nil)

            // 聖劍傳說 3：浮動 Ring Command 環狀選單鈕
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                    showRingMenu.toggle()
                }
            } label: {
                Text("💍")
                    .font(.title2)
                    .frame(width: 52, height: 52)
                    .background(
                        Circle().fill(
                            RadialGradient(colors: [.blue, Color(red: 0.12, green: 0.11, blue: 0.29)], center: .topLeading, startRadius: 4, endRadius: 36)
                        )
                    )
                    .overlay(Circle().stroke(Color(red: 1.0, green: 0.85, blue: 0.42), lineWidth: 2))
                    .shadow(color: Color(red: 1.0, green: 0.85, blue: 0.42).opacity(0.5), radius: 10)
            }
            .padding(.trailing, 18)
            .padding(.bottom, 64)

            if showRingMenu {
                RingCommandOverlay(
                    isPresented: $showRingMenu,
                    onSelectTab: { tab in
                        selectedTab = tab
                        showRingMenu = false
                    },
                    onCycleTheme: {
                        theme.cycleNext()
                    },
                    onRefresh: {
                        Task { await api.refreshUsage() }
                        showRingMenu = false
                    }
                )
            }
        }
        .task {
            await api.refreshUsage()
        }
    }
}

struct RingCommandOverlay: View {
    @Binding var isPresented: Bool
    let onSelectTab: (Int) -> Void
    let onCycleTheme: () -> Void
    let onRefresh: () -> Void

    private let radius: CGFloat = 98

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation { isPresented = false }
                }

            ZStack {
                Circle()
                    .stroke(style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    .foregroundStyle(Color(red: 1.0, green: 0.85, blue: 0.42).opacity(0.5))
                    .frame(width: radius * 2, height: radius * 2)

                Button {
                    withAnimation { isPresented = false }
                } label: {
                    VStack(spacing: 2) {
                        Text("⚔️").font(.title3)
                        Text("關閉輪盤").font(.caption2.bold())
                    }
                    .foregroundStyle(Color(red: 1.0, green: 0.85, blue: 0.42))
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(Color(red: 0.08, green: 0.11, blue: 0.28)))
                    .overlay(Circle().stroke(Color(red: 1.0, green: 0.85, blue: 0.42), lineWidth: 2))
                }

                ringNode(icon: "🎮", title: "ROM", angleDeg: -90) { onSelectTab(0) }
                ringNode(icon: "📺", title: "投影", angleDeg: -30) { onSelectTab(2) }
                ringNode(icon: "🕹️", title: "手把", angleDeg: 30) { onSelectTab(1) }
                ringNode(icon: "✨", title: "風格", angleDeg: 90) { onCycleTheme() }
                ringNode(icon: "⚙️", title: "設定", angleDeg: 150) { onSelectTab(3) }
                ringNode(icon: "🔄", title: "更新", angleDeg: 210) { onRefresh() }
            }
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private func ringNode(icon: String, title: String, angleDeg: Double, action: @escaping () -> Void) -> some View {
        let rad = angleDeg * .pi / 180.0
        return Button(action: action) {
            VStack(spacing: 1) {
                Text(icon).font(.headline)
                Text(title).font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(width: 54, height: 54)
            .background(Circle().fill(Color(red: 0.12, green: 0.16, blue: 0.42)))
            .overlay(Circle().stroke(Color.cyan.opacity(0.85), lineWidth: 2))
            .shadow(color: .cyan.opacity(0.35), radius: 6)
        }
        .offset(x: cos(rad) * radius, y: sin(rad) * radius)
    }
}

// MARK: - 1. 模擬器 ROM、容量監控與存檔管理頁
struct GamesView: View {
    @ObservedObject var api: CubicAPI
    @ObservedObject var theme: ThemeManager
    @State private var entries: [FSEntry] = []
    @State private var isLoading = false
    @State private var showImporter = false
    @State private var importTargetPlatform: String = "nes"
    @State private var alertMessage: String?
    @State private var downloadedFileURL: URL?
    @State private var showShareSheet = false

    var body: some View {
        NavigationStack {
            List {
                // 1. 小電視 SD 卡可用容量區塊
                Section("小電視儲存空間") {
                    if let u = api.usage {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("可用：\(ByteCountFormatter.string(fromByteCount: u.available_bytes, countStyle: .file))")
                                    .font(.headline)
                                    .foregroundStyle(u.usedRatio > 0.9 ? .red : .green)
                                Spacer()
                                Text("總計：\(ByteCountFormatter.string(fromByteCount: u.total_bytes, countStyle: .file))")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(value: u.usedRatio)
                                .tint(u.usedRatio > 0.9 ? .red : .blue)
                            Text("已使用 \(ByteCountFormatter.string(fromByteCount: u.used_bytes, countStyle: .file)) (\(Int(u.usedRatio * 100))%)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        HStack {
                            Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                            Text("尚未連上小電視 (\(api.baseURL))")
                            Spacer()
                            Button("重試") { Task { await loadAll() } }
                        }
                    }
                }

                // 2. 上傳遊戲 ROM 或 存檔
                Section("上傳遊戲 ROM / 還原存檔") {
                    Button {
                        showImporter = true
                    } label: {
                        Label("從「檔案」選擇 ROM 或存檔 (.nes / .gb / .gbc / .md / .sav)", systemImage: "square.and.arrow.up")
                    }
                    .disabled(api.isUploading)

                    if api.isUploading {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(api.uploadStatusText).font(.caption)
                            ProgressView(value: api.uploadProgress)
                        }
                    }

                    Picker("若為存檔(.sav/.srm)，目標平台", selection: $importTargetPlatform) {
                        Text("NES (.nes)").tag("nes")
                        Text("Game Boy (.gb)").tag("gb")
                        Text("GB Color (.gbc)").tag("gbc")
                        Text("Mega Drive (.md)").tag("md")
                    }
                    .font(.caption)
                }

                // 3. /sd/roms 遊戲與存檔清單
                Section("小電視內的遊戲與存檔 (/sd/roms)") {
                    if isLoading {
                        ProgressView("讀取中...")
                    } else if entries.isEmpty {
                        Text("目前沒有讀取到 ROM 或存檔，請下拉更新").foregroundStyle(.secondary)
                    } else {
                        ForEach(entries) { item in
                            HStack {
                                let ext = (item.name as NSString).pathExtension.lowercased()
                                let isSave = CubicAPI.saveExtensions.contains(ext)
                                Image(systemName: isSave ? "sdcard.fill" : "cpu")
                                    .foregroundStyle(isSave ? .orange : .blue)
                                VStack(alignment: .leading) {
                                    Text(item.name).font(.body)
                                    Text(item.path).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let sz = item.size {
                                    Text(ByteCountFormatter.string(fromByteCount: sz, countStyle: .file))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Button {
                                    Task { await downloadItem(item) }
                                } label: {
                                    Image(systemName: "arrow.down.circle")
                                }
                                .buttonStyle(.borderless)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await deleteItem(item) }
                                } label: {
                                    Label("刪除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("模擬器與存檔")
            .scrollContentBackground(theme.current == .iosDefault ? .visible : .hidden)
            .background(theme.current.backgroundGradient.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        theme.cycleNext()
                    } label: {
                        Label(theme.current.rawValue, systemImage: "sparkles")
                            .font(.caption)
                    }
                }
            }
            .refreshable { await loadAll() }
            .task { await loadAll() }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.data, .item],
                allowsMultipleSelection: true
            ) { result in
                handleImport(result)
            }
            .sheet(isPresented: $showShareSheet) {
                if let url = downloadedFileURL {
                    ShareSheet(items: [url])
                }
            }
            .alert("提示", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
                Button("確定", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private func loadAll() async {
        isLoading = true
        await api.refreshUsage()
        var collected: [FSEntry] = []
        if let roots = try? await api.listDirectory("/sd/roms") {
            for dir in roots where dir.is_dir {
                if let sub = try? await api.listDirectory(dir.path) {
                    collected.append(contentsOf: sub.filter { !$0.is_dir })
                }
            }
            collected.append(contentsOf: roots.filter { !$0.is_dir })
        }
        entries = collected.sorted { $0.path < $1.path }
        isLoading = false
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        Task {
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }

                let name = url.lastPathComponent
                let ext = url.pathExtension.lowercased()
                let platform: String
                if let mapped = CubicAPI.romPlatforms[ext] {
                    platform = mapped
                } else if CubicAPI.saveExtensions.contains(ext) {
                    platform = importTargetPlatform
                } else {
                    alertMessage = "不支援的檔案格式：\(name)"
                    continue
                }

                let remotePath = "/sd/roms/\(platform)/\(name)"
                do {
                    try await api.uploadFile(localURL: url, remotePath: remotePath)
                } catch {
                    alertMessage = "上傳失敗：\(error.localizedDescription)"
                }
            }
            await loadAll()
        }
    }

    private func downloadItem(_ item: FSEntry) async {
        do {
            let local = try await api.downloadFile(remotePath: item.path)
            downloadedFileURL = local
            showShareSheet = true
        } catch {
            alertMessage = "下載失敗：\(error.localizedDescription)"
        }
    }

    private func deleteItem(_ item: FSEntry) async {
        do {
            try await api.removeFile(remotePath: item.path)
            await loadAll()
        } catch {
            alertMessage = "刪除失敗：\(error.localizedDescription)"
        }
    }
}

// MARK: - 2. 無線手把頁 (原生 SwiftUI 聖劍 3 風格 + /hidpad/ 雙模式)
struct GamepadView: View {
    @ObservedObject var api: CubicAPI
    @ObservedObject var theme: ThemeManager
    @State private var useNativePad: Bool = true
    @State private var reloadTrigger = UUID()
    @State private var lastPressed: String = "待命中"
    @State private var bridgeWebView: WKWebView?

    var body: some View {
        NavigationStack {
            ZStack {
                theme.current.backgroundGradient.ignoresSafeArea()

                // 隱藏或顯示的 /hidpad/ WebView（原生模式時作為事件橋接）
                if let url = URL(string: "\(api.baseURL)/hidpad/") {
                    WebViewContainer(url: url, reloadTrigger: reloadTrigger) { web in
                        DispatchQueue.main.async { self.bridgeWebView = web }
                    }
                    .opacity(useNativePad ? 0.001 : 1.0)
                    .allowsHitTesting(!useNativePad)
                }

                if useNativePad {
                    VStack(spacing: 18) {
                        HStack {
                            Text("✦ \(theme.current.rawValue) ✦")
                                .font(.caption.bold())
                                .foregroundStyle(theme.current.accentColor)
                            Spacer()
                            Text("按鍵：\(lastPressed)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal)

                        Spacer()

                        HStack(spacing: 24) {
                            // 左側：聖劍 3 十字方向鍵 (D-Pad)
                            VStack(spacing: 6) {
                                padButton("▲", key: "ArrowUp", code: 38)
                                HStack(spacing: 6) {
                                    padButton("◀", key: "ArrowLeft", code: 37)
                                    Circle()
                                        .fill(theme.current.cardBackground)
                                        .frame(width: 48, height: 48)
                                        .overlay(Circle().stroke(theme.current.borderColor.opacity(0.6), lineWidth: 1.5))
                                    padButton("▶", key: "ArrowRight", code: 39)
                                }
                                padButton("▼", key: "ArrowDown", code: 40)
                            }

                            Spacer()

                            // 右側：A / B / X / Y 菱形動作鍵
                            VStack(spacing: 8) {
                                actionButton("X", key: "KeyX", code: 88, color: .cyan)
                                HStack(spacing: 16) {
                                    actionButton("Y", key: "KeyY", code: 89, color: .green)
                                    actionButton("A", key: "KeyA", code: 65, color: .red)
                                }
                                actionButton("B", key: "KeyB", code: 66, color: .orange)
                            }
                        }
                        .padding(.horizontal, 20)

                        // 底部 SELECT / START 功能鍵
                        HStack(spacing: 28) {
                            pillControlButton("SELECT", key: "ShiftLeft", code: 16)
                            pillControlButton("START", key: "Enter", code: 13)
                        }
                        .padding(.top, 10)

                        Spacer()
                    }
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle(useNativePad ? "聖劍3 原生手把" : "原廠手把 (/hidpad/)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(useNativePad ? "切原廠網頁" : "切聖劍3原生") {
                        useNativePad.toggle()
                    }
                    .font(.caption.bold())
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        reloadTrigger = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }

    private func padButton(_ label: String, key: String, code: Int) -> some View {
        Button {
            triggerKey(label: label, key: key, code: code)
        } label: {
            Text(label)
                .font(.title3.bold())
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(RoundedRectangle(cornerRadius: 12).fill(theme.current.primaryButtonGradient))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.current.borderColor.opacity(0.9), lineWidth: 1.5))
                .shadow(color: theme.current.accentColor.opacity(0.35), radius: 5)
        }
    }

    private func actionButton(_ label: String, key: String, code: Int, color: Color) -> some View {
        Button {
            triggerKey(label: label, key: key, code: code)
        } label: {
            Text(label)
                .font(.headline.bold())
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(Circle().fill(color.gradient))
                .overlay(Circle().stroke(theme.current.borderColor.opacity(0.9), lineWidth: 2))
                .shadow(color: color.opacity(0.45), radius: 6)
        }
    }

    private func pillControlButton(_ label: String, key: String, code: Int) -> some View {
        Button {
            triggerKey(label: label, key: key, code: code)
        } label: {
            Text(label)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Capsule().fill(theme.current.cardBackground))
                .overlay(Capsule().stroke(theme.current.borderColor.opacity(0.85), lineWidth: 1.5))
        }
    }

    private func triggerKey(label: String, key: String, code: Int) {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred()
        lastPressed = label
        let js = """
        (function(){
          var evDown = new KeyboardEvent('keydown', {key:'\(key)', keyCode:\(code), which:\(code), bubbles:true});
          var evUp = new KeyboardEvent('keyup', {key:'\(key)', keyCode:\(code), which:\(code), bubbles:true});
          document.dispatchEvent(evDown);
          setTimeout(function(){ document.dispatchEvent(evUp); }, 65);
        })();
        """
        bridgeWebView?.evaluateJavaScript(js, completionHandler: nil)
    }
}

struct WebViewContainer: UIViewRepresentable {
    let url: URL
    let reloadTrigger: UUID
    var onReady: ((WKWebView) -> Void)? = nil

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.scrollView.isScrollEnabled = false
        web.load(URLRequest(url: url))
        onReady?(web)
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != url {
            uiView.load(URLRequest(url: url))
        }
    }
}

// MARK: - 3. 影片自動裁切縮放 320x240 上傳頁
struct VideoUploadView: View {
    @ObservedObject var api: CubicAPI
    @ObservedObject var theme: ThemeManager
    @State private var selectedItem: PhotosPickerItem?
    @State private var cropMode: CropMode = .fill
    @State private var processProgress: Double = 0
    @State private var isProcessing = false
    @State private var statusMessage = "請從相簿選擇任意影片"

    var body: some View {
        NavigationStack {
            Form {
                Section("轉檔規格 (自動最佳化)") {
                    Picker("畫面比例處理", selection: $cropMode) {
                        ForEach(CropMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    Text("目標解析度：320 × 240 · 24 FPS · MP4")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("一鍵投影到小電視") {
                    PhotosPicker(selection: $selectedItem, matching: .videos) {
                        HStack {
                            Image(systemName: "play.tv.fill")
                                .font(.title2)
                            VStack(alignment: .leading) {
                                Text("一鍵手機影片投影")
                                    .font(.headline)
                                Text("自動裁切 320×240 並立即推送至小電視")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background(theme.current.primaryButtonGradient)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(isProcessing || api.isUploading)

                    if isProcessing {
                        VStack(alignment: .leading) {
                            Text("正在裁切縮放為 320×240... \(Int(processProgress * 100))%")
                            ProgressView(value: processProgress)
                        }
                    }

                    if api.isUploading {
                        VStack(alignment: .leading) {
                            Text("\(api.uploadStatusText) \(Int(api.uploadProgress * 100))%")
                            ProgressView(value: api.uploadProgress)
                        }
                    }

                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("影片裁切上傳")
            .onChange(of: selectedItem) { _, newItem in
                guard let newItem else { return }
                Task { await processAndUpload(newItem) }
            }
        }
    }

    private func processAndUpload(_ item: PhotosPickerItem) async {
        isProcessing = true
        processProgress = 0
        statusMessage = "正在讀取相簿影片..."
        defer { isProcessing = false }

        do {
            guard let movieData = try await item.loadTransferable(type: Data.self) else {
                statusMessage = "無法讀取影片資料"
                return
            }
            let srcURL = FileManager.default.temporaryDirectory.appendingPathComponent("src_\(UUID().uuidString).mov")
            try movieData.write(to: srcURL)
            defer { try? FileManager.default.removeItem(at: srcURL) }

            statusMessage = "正在自動裁切縮放為 320×240..."
            let outURL = try await VideoProcessor.export320x240(sourceURL: srcURL, cropMode: cropMode) { p in
                Task { @MainActor in self.processProgress = p }
            }
            defer { try? FileManager.default.removeItem(at: outURL) }

            isProcessing = false
            statusMessage = "轉檔完成，正在上傳至小電視..."
            try await api.uploadFile(localURL: outURL, remotePath: "/sd/videos/\(outURL.lastPathComponent)", contentType: "video/mp4")
            statusMessage = "✅ 上傳成功！已存入 /sd/videos/\(outURL.lastPathComponent)"
        } catch {
            statusMessage = "❌ 失敗：\(error.localizedDescription)"
        }
    }
}

// MARK: - 4. 連線設定頁
struct SettingsView: View {
    @ObservedObject var api: CubicAPI
    @ObservedObject var theme: ThemeManager

    var body: some View {
        NavigationStack {
            Form {
                Section("聖劍傳說 3 UI/UX 主題風格 (學術研究)") {
                    Picker("介面風格", selection: $theme.current) {
                        ForEach(ManaTheme.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                }
                Section("小電視網路位址") {
                    TextField("Base URL", text: $api.baseURL)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                    Button("測試連線與更新容量") {
                        Task { await api.refreshUsage() }
                    }
                    HStack {
                        Text("連線狀態")
                        Spacer()
                        Text(api.isConnected ? "已連線" : "未連線")
                            .foregroundStyle(api.isConnected ? .green : .red)
                    }
                }
                Section("使用提醒") {
                    Text("1. 請先將 iPhone Wi-Fi 連上 clocteck-cubic-422C。\n2. 預設網址為 http://192.168.18.1。\n3. 遊戲存檔 (.sav/.srm) 可於「模擬器 ROM」分頁左滑刪除或點下載圖示備份到 iPhone。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("連線設定")
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
