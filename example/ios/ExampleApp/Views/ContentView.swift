#if DEBUG
    // The sample stack below reaches the SDK's internal overlay manager.
    @testable import PoltioSDK
#else
    import PoltioSDK
#endif
import SwiftUI

struct SDKStatusView: View {
    @State private var identifiedUserId: String = ""
    @State private var eventStatusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text("Poltio SDK Status")) {
                    HStack {
                        Text("Initialization")
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: PoltioSDK.shared.isInitialized ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(PoltioSDK.shared.isInitialized ? .green : .red)
                            Text(PoltioSDK.shared.isInitialized ? "Initialized" : "Not Initialized")
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        Text("SDK ID")
                        Spacer()
                        Text(PoltioSDK.shared.sdkId)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                    }

                    if let clientKey = PoltioSDK.shared.clientKey {
                        HStack {
                            Text("Client Key")
                            Spacer()
                            Text(clientKey)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        Text("PUID")
                        Spacer()
                        Text(PoltioSDK.shared.puid ?? "None")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("User Identification")) {
                    HStack {
                        TextField("Enter User ID / PUID", text: $identifiedUserId)
                        Button("Identify") {
                            guard !identifiedUserId.isEmpty else { return }
                            PoltioSDK.identify(puid: identifiedUserId)
                            eventStatusMessage = "Identified user: \(identifiedUserId)"
                        }
                        .disabled(identifiedUserId.isEmpty)
                    }

                    if PoltioSDK.shared.puid != nil {
                        Button("Clear User (Logout)", role: .destructive) {
                            PoltioSDK.identify(puid: nil)
                            identifiedUserId = ""
                            eventStatusMessage = "Cleared PUID"
                        }
                    }
                }

                Section(header: Text("Test Dynamic Screen Views")) {
                    Button(action: {
                        PoltioSDK.track(event: "view", params: ["url": "poltiodemo://home"])
                        eventStatusMessage = "Tracked 'view' for 'poltiodemo://home'"
                    }) {
                        HStack {
                            Image(systemName: "storefront")
                                .foregroundColor(.blue)
                            Text("Track View Home (poltiodemo://home)")
                        }
                    }

                    // No screen tracks the bare PLP URL (category pages track plp/<category>), so
                    // this is the way to show a widget aimed at it.
                    Button(action: {
                        PoltioSDK.track(event: "view", params: ["url": "poltiodemo://plp"])
                        eventStatusMessage = "Tracked 'view' for 'poltiodemo://plp'"
                    }) {
                        HStack {
                            Image(systemName: "square.grid.2x2")
                                .foregroundColor(.orange)
                            Text("Track View PLP (poltiodemo://plp)")
                        }
                    }

                    Button(action: {
                        PoltioSDK.track(event: "view", params: ["url": "poltiodemo://plp/phones"])
                        eventStatusMessage = "Tracked 'view' for 'poltiodemo://plp/phones'"
                    }) {
                        HStack {
                            Image(systemName: "iphone")
                                .foregroundColor(.teal)
                            Text("Track View Phones (poltiodemo://plp/phones)")
                        }
                    }

                    Button(action: {
                        PoltioSDK.track(event: "view", params: ["url": "poltiodemo://plp/tvs"])
                        eventStatusMessage = "Tracked 'view' for 'poltiodemo://plp/tvs'"
                    }) {
                        HStack {
                            Image(systemName: "tv")
                                .foregroundColor(.indigo)
                            Text("Track View TVs (poltiodemo://plp/tvs)")
                        }
                    }

                    Button(action: {
                        PoltioSDK.track(event: "view", params: ["url": "poltiodemo://plp/laptops"])
                        eventStatusMessage = "Tracked 'view' for 'poltiodemo://plp/laptops'"
                    }) {
                        HStack {
                            Image(systemName: "laptopcomputer")
                                .foregroundColor(.purple)
                            Text("Track View Laptops (poltiodemo://plp/laptops)")
                        }
                    }

                    Button(action: {
                        PoltioSDK.track(event: "view", params: ["url": LookbookView.trackedURL])
                        eventStatusMessage = "Tracked 'view' for '\(LookbookView.trackedURL)'"
                    }) {
                        HStack {
                            Image(systemName: "sparkles")
                                .foregroundColor(.brown)
                            Text("Track View Lookbook (\(LookbookView.trackedURL))")
                        }
                    }

                    #if DEBUG
                        ForEach(["expanded", "compact"], id: \.self) { format in
                            Button(action: {
                                eventStatusMessage = "Loading the sample \(format) stack..."
                                SampleStackWidget.show(format: format) { eventStatusMessage = $0 }
                            }) {
                                HStack {
                                    Image(systemName: "rectangle.stack.fill")
                                        .foregroundColor(.pink)
                                    Text("Show Sample Stack (\(format))")
                                }
                            }
                        }
                    #endif

                    NavigationLink(destination: ProductCardDemoView()) {
                        HStack {
                            Image(systemName: "rectangle.grid.2x2")
                                .foregroundColor(.pink)
                            Text("Product Card Demo (\(ProductCardDemoView.trackedURL))")
                        }
                    }
                    Button(role: .destructive, action: {
                        PoltioSDK.hideTrigger()
                        eventStatusMessage = "Hidden Active Trigger Overlay"
                    }) {
                        HStack {
                            Image(systemName: "xmark.circle")
                            Text("Hide Active Trigger")
                        }
                    }
                }

                Section(header: Text("Manual Event Tracking")) {
                    Button("Track Custom View Event") {
                        PoltioSDK.track(event: "view", params: ["url": "poltiodemo://manual_track"])
                        eventStatusMessage = "Tracked 'view' event for 'poltiodemo://manual_track'"
                    }

                    Button("Record Purchase") {
                        let orderId = "order_\(UUID().uuidString.prefix(8))"
                        PoltioSDK.recordPurchase(
                            orderId: orderId,
                            value: 99.99,
                            url: "poltiodemo://checkout/complete",
                            currency: "USD",
                            items: [PoltioPurchaseItem(id: "sku_123", name: "Wireless Headphones", quantity: 1, value: 99.99)]
                        )
                        eventStatusMessage = "Recorded purchase '\(orderId)'"
                    }
                }

                if let message = eventStatusMessage {
                    Section(header: Text("Last Action")) {
                        Text(message)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Poltio SDK")
        }
    }
}

#if DEBUG
    /// A hand-made stack ("Multi") trigger, until stage has a stack widget saved on a screen URL. Its
    /// cards open the contents of the demo screens' own stage widgets, so each one opens for real.
    enum SampleStackWidget {
        private static let demoURLs = ["poltiodemo://home", "poltiodemo://plp/phones", "poltiodemo://plp/tvs"]
        // The web stack test page's card image; the demo widgets' own images are trigger banners, not card photos.
        private static let cardImage = "https://storage.googleapis.com/poltio/widget/cosmetics.png"
        private static let looks: [[String: Any]] = [
            ["title": "Shopping Assistant", "desc": "Let's find what fits you", "button": "Start", "bg": "#f2a38f", "button_bg": "#b8324a", "opacity": "60"],
            ["title": "Phone Finder", "desc": "Pick your next phone", "button": "Start", "bg": "#8fb8f2", "button_bg": "#2a4fa0", "opacity": "60"],
            ["title": "TV Finder", "desc": "The right screen for your room", "button": "Start", "bg": "#9be0c0", "button_bg": "#1f7a55", "opacity": "60"],
        ]

        static func show(format: String, status: @escaping (String) -> Void) {
            guard let key = PoltioSDK.shared.clientKey else {
                status("Configure the SDK first.")
                return
            }
            let group = DispatchGroup()
            let lock = NSLock()
            var resolved: [Int: PoltioWidgetResponse] = [:]
            for (index, url) in demoURLs.enumerated() {
                group.enter()
                _ = PoltioSDK.shared.apiClient.resolveMobileWidget(clientKey: key, deviceId: PoltioSDK.shared.sdkId, targetURL: url) { result in
                    if case let .success(widget) = result {
                        lock.lock()
                        resolved[index] = widget
                        lock.unlock()
                    }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                let widgets = resolved.sorted { $0.key < $1.key }.map(\.value)
                guard widgets.count >= 2 else {
                    status("Sample stack needs at least two demo screens with a stage widget; found \(widgets.count).")
                    return
                }
                let cards = zip(widgets, looks).map { widget, look in
                    look.merging(["content": widget.publicId, "image": cardImage]) { _, new in new }
                }
                guard let data = try? JSONSerialization.data(withJSONObject: cards), let json = String(data: data, encoding: .utf8) else { return }
                let options = PoltioOverlayOptions(triggerType: "stack", floatingInitialPosition: "active", floatingPosition: "bottom-right", stackCards: json, stackFormat: format)
                PoltioOverlayManager.shared.showTrigger(widget: PoltioWidgetResponse(publicId: widgets[0].publicId, overlayOptions: options, widgetId: widgets[0].widgetId))
                status("Showing the sample \(format) stack with \(cards.count) cards.")
            }
        }
    }
#endif

enum AppTab: Int, CaseIterable, Identifiable {
    case shop = 0
    case phones = 1
    case tvs = 2
    case lookbook = 3
    case sdkInfo = 4

    var id: Int {
        rawValue
    }
}

struct ContentView: View {
    @State private var selectedTab: AppTab = .shop

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView()
                .tabItem {
                    Label("Shop", systemImage: "storefront.fill")
                }
                .tag(AppTab.shop)

            NavigationStack {
                PLPView(category: .phones)
            }
            .tabItem {
                Label("Phones", systemImage: "iphone")
            }
            .tag(AppTab.phones)

            NavigationStack {
                PLPView(category: .tvs)
            }
            .tabItem {
                Label("TVs", systemImage: "tv")
            }
            .tag(AppTab.tvs)

            // Laptops stays reachable from Shop's categories; a sixth tab would push SDK Info under "More".
            LookbookView()
                .tabItem {
                    Label("Lookbook", systemImage: "sparkles")
                }
                .tag(AppTab.lookbook)

            SDKStatusView()
                .tabItem {
                    Label("SDK Info", systemImage: "tag.fill")
                }
                .tag(AppTab.sdkInfo)
        }
        .onAppear {
            PoltioSDK.track(event: "view", params: ["url": "poltiodemo://home"])
        }
        .onChange(of: selectedTab) { newTab in
            switch newTab {
            case .shop:
                PoltioSDK.track(event: "view", params: ["url": "poltiodemo://home"])
            case .phones:
                PoltioSDK.track(event: "view", params: ["url": "poltiodemo://plp/phones"])
            case .tvs:
                PoltioSDK.track(event: "view", params: ["url": "poltiodemo://plp/tvs"])
            case .lookbook:
                PoltioSDK.track(event: "view", params: ["url": LookbookView.trackedURL])
            case .sdkInfo:
                PoltioSDK.track(event: "view", params: ["url": "poltiodemo://sdk_info"])
            }
        }
    }
}
