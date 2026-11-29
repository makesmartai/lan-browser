import SwiftUI
import UIKit
import WebKit

// Explicit wrapper name avoids the SDK’s same-named State macro.
private typealias ViewState<Value> = SwiftUI.State<Value>

private struct BookmarkDraft: Identifiable {
    let id = UUID()
    var bookmark: Bookmark
    var isNew: Bool
}

private enum BrowserSheet: Identifiable {
    case bookmark(BookmarkDraft)
    case download(DownloadExport)
    case diagnostics(DiagnosticsTarget)
    case response(PageResponse)
    case certificate(CertificateIssue)

    var id: UUID {
        switch self {
        case .response(let response): return response.id
        case .certificate(let issue): return issue.id
        case .bookmark(let draft): return draft.id
        case .download(let export): return export.id
        case .diagnostics(let target): return target.id
        }
    }
}

struct BrowserScreen: View {
    @StateObject private var session = BrowserSession()
    @StateObject private var store = BookmarkStore()
    @StateObject private var devices: DeviceStore
    @StateObject private var network: LocalNetwork
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.interfaceIdiom) private var idiom
    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @StateObject private var keyboard = KeyboardState()
    @FocusState private var addressFocused: Bool
    @AppStorage(OpenBookmarksIn.defaultsKey) private var openPreference = OpenBookmarksIn.newTab
    @AppStorage(PasswordPolicy.enabledKey) private var offerToSavePasswords = true
    @AppStorage(TrustedNetworkNotice.acceptedKey) private var noticeAccepted = false
    @ViewState private var renaming: DeviceRename?
    @ViewState private var addressInput = ""
    @ViewState private var sheet: BrowserSheet?
    @ViewState private var exportingDownload = false
    @ViewState private var editingAddress = false
    @ViewState private var showingInfo = false
    @ViewState private var bookmarkAfterInfo = false
    @ViewState private var showingSettings = false
    @ViewState private var showingTabs = false
    @ViewState private var hiddenResponse: UUID?
    @ViewState private var choosingScan = false
    /// The iPhone Duo’s fold while the device is half folded, in window coordinates.
    @ViewState private var windowFold: Fold?
    /// Where the browser content starts in the window, to place the fold within it.
    @ViewState private var contentOrigin = CGPoint.zero
    /// Editing the address in the field below a side-to-side fold rather than in the sheet.
    @ViewState private var inlineAddress = false
    @ViewState private var addressSelection: TextSelection?

    init() {
        let devices = DeviceStore()
        _devices = StateObject(wrappedValue: devices)
        _network = StateObject(wrappedValue: LocalNetwork(devices: devices))
    }

    private var tab: BrowserTab { session.selectedTab }
    private var usesTopBar: Bool { BrowserLayout.usesTopBar(idiom: idiom, sizeClass: sizeClass) }
    private var usesCompactBottomBar: Bool { BrowserLayout.usesCompactBottomBar(idiom: idiom, sizeClass: sizeClass) }
    /// On the closed iPhone Duo the browser controls go in the system’s side strip, in the open
    /// Duo’s order with Back at the top, and the floating bar keeps the menu and address.
    private var controlsInSideStrip: Bool { usesCompactBottomBar && hasVerticalBar && split == nil }

    /// The fold in the browser content’s own coordinates.
    private var fold: Fold? { windowFold?.relative(to: contentOrigin) }

    /// Half folded like a laptop with a keyboard up, the page keeps the top half and the
    /// controls sit just below the fold, above the keyboard.
    private var split: FoldSplit? {
        guard let fold, fold.isHorizontal, !usesTopBar, keyboard.isVisible || inlineAddress,
              noticeAccepted, sheet == nil, !editingAddress, !showingInfo, !showingSettings,
              !showingTabs, renaming == nil else { return nil }
        var barTop = fold.frame.maxY + FoldSplit.gap
        // A keyboard reaching past the fold pushes the bar, and the page with it, up above it.
        if let keyboardTop = keyboard.frame.map({ $0.minY - contentOrigin.y }) {
            barTop = min(barTop, keyboardTop - FoldSplit.barHeight - FoldSplit.gap)
        }
        return FoldSplit(pageHeight: max(0, min(fold.frame.minY, barTop - FoldSplit.gap)), barTop: barTop)
    }

    var body: some View {
        // On iPhone the browser controls live in the system bottom toolbar so that on the
        // foldable iPhone Duo the system can move them into the side strip, as Safari does.
        NavigationStack {
            ZStack {
                // The response strip sits above the page rather than over it, so it never hides content.
                VStack(spacing: 0) {
                    if let issue = tab.certificateIssue {
                        CertificateStrip(issue: issue) { sheet = .certificate(issue) }
                            .stripBeforeFold(fold)
                    }
                    responseBanner
                    BrowserWebView(webView: tab.webView)
                        .id(tab.id)
                        .ignoresSafeArea(.container, edges: usesCompactBottomBar ? .bottom : [])
                }
                .opacity(tab.showingStartPage ? 0 : 1)
                .allowsHitTesting(!tab.showingStartPage && tab.pageError == nil)
                .accessibilityHidden(tab.showingStartPage || tab.pageError != nil)
                if tab.showingStartPage {
                    bookmarksHome
                } else if let error = tab.pageError {
                    ContentUnavailableView {
                        // When the server did answer, its status is the headline, not a generic failure.
                        Label(tab.errorResponse.map { "HTTP \($0.statusLine)" } ?? "Page unavailable",
                              systemImage: tab.errorResponse == nil ? "wifi.exclamationmark" : "exclamationmark.triangle")
                    } description: {
                        Text(error).textSelection(.enabled)
                    } actions: {
                        Button("Retry") { tab.retry() }.buttonStyle(.borderedProminent)
                        if let response = tab.response { Button("Response Details") { sheet = .response(response) } }
                        if let url = URL(string: tab.address), DiagnosticTarget(url: url) != nil {
                            Button("Diagnose") { sheet = .diagnostics(DiagnosticsTarget(url: url)) }
                        }
                        Button("Edit Address") { editAddress() }
                    }
                    .inFirstPane(of: fold)
                    .background(Color(uiColor: .systemBackground))
                }
            }
            .overlay(alignment: .top) { loadingIndicator }
            .overlay(alignment: .bottom) { downloadIndicator }
            // Only frames change between the layouts, so the web view keeps its keyboard focus.
            .frame(maxHeight: split?.pageHeight ?? .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .top) {
                if let split {
                    // Measured from the content’s top edge, not from below the top safe area.
                    foldBar.padding(.top, split.barTop)
                        .ignoresSafeArea(.container, edges: .top)
                }
            }
            .ignoresSafeArea(.keyboard, edges: split == nil ? [] : .bottom)
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { contentOrigin = $0 }
            .safeAreaBar(edge: .bottom) {
                if usesCompactBottomBar && split == nil {
                    compactBottomBar
                }
            }
            .toolbar(split == nil ? .automatic : .hidden, for: .bottomBar)
            .navigationTitle(listPageTitle ?? "LAN Browser")
            .navigationBarTitleDisplayMode((usesTopBar || showsDone) && !tab.showingStartPage ? .inline : .automatic)
            .toolbar(tab.showingStartPage || usesTopBar || showsDone ? .visible : .hidden, for: .navigationBar)
            .toolbar { browserToolbar }
            // Choosing Custom before its ports were ever reviewed opens Settings › Custom Scan Ports.
            .onChange(of: network.showingCustomPorts) { _, show in
                if show && !showingSettings { showingSettings = true }
            }
        }
        .background {
            // The whole window, so the keyboard never shrinks this view off the fold.
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: Fold?.self, of: Fold.active(in:)) { found in
                    // A keyboard reaching over the fold can move this view off it, so keep the
                    // fold until the hinge says the device is no longer half folded.
                    if found != nil || !keyboard.isVisible { windowFold = found }
                }
                .modifier(HingeWatch { partiallyOpen in
                    if !partiallyOpen { windowFold = nil }
                })
        }
        .focusedSceneValue(\.browserActions, browserActions)
        .onChange(of: tab.address, initial: true) { _, value in
            if !editingAddress && !addressFocused { addressInput = value }
        }
        .onChange(of: addressFocused) { _, focused in
            // Leaving the field without going anywhere puts the current address back.
            if !focused {
                addressInput = tab.address
                inlineAddress = false
            }
        }
        .onChange(of: editingAddress) { _, editing in
            if editing { addressInput = tab.address }
        }
        .onChange(of: session.export?.id) { _, _ in presentPendingDownload() }
        .onChange(of: tab.showingStartPage && scenePhase == .active, initial: true) { _, visible in
            network.setVisible(visible, bookmarks: store.bookmarks)
        }
        .onChange(of: scenePhase) { _, phase in
            network.setForeground(phase != .background)
            network.setActive(phase == .active)
            if phase != .active { session.passwordOffer = nil }
            if phase == .background { session.saveTabs() }
        }
        .onChange(of: store.bookmarks) { _, bookmarks in network.bookmarksChanged(bookmarks) }
        .sheet(isPresented: Binding(get: { !noticeAccepted }, set: { _ in })) {
            TrustedNetworkNotice { noticeAccepted = true }
        }
        // Waits for the bookmark list, so turning the feature on from Settings asks there instead.
        .firstScanPrompt(network, active: firstScanActive)
        .sheet(isPresented: $editingAddress) {
            AddressEntry(text: $addressInput) { open(addressInput) }
        }
        .sheet(isPresented: $showingSettings, onDismiss: { network.showingCustomPorts = false }) {
            SettingsView(
                session: session, network: network, devices: devices,
                signInBookmarked: store.existing(for: Bookmark.wifiSignIn.url) != nil,
                addSignIn: addSignInBookmark
            ) {
                showingSettings = false
                tab.openBrowserCheck()
            }
        }
        .sheet(isPresented: $showingInfo, onDismiss: {
            if bookmarkAfterInfo {
                bookmarkAfterInfo = false
                newBookmark()
            }
        }) {
            PageInfoSheet(info: tab.pageInfo(), devices: devices, lookUp: network.isEnabled) {
                bookmarkAfterInfo = true
                showingInfo = false
            }
        }
        .fullScreenCover(isPresented: $showingTabs) {
            TabSwitcher(session: session, devices: devices)
        }
        .alert("Rename Device", isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } }
        )) {
            TextField(DeviceStore.defaultName(for: renaming?.host ?? ""), text: Binding(
                get: { renaming?.name ?? "" }, set: { renaming?.name = $0 }
            ))
            .textInputAutocapitalization(.never)
            Button("Save") {
                if let renaming { devices.rename(renaming.host, to: renaming.name) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Shown for every bookmark on \(renaming?.host ?? "this device"). Leave it empty to use the default name.")
        }
        .sheet(item: $sheet, onDismiss: {
            if exportingDownload {
                exportingDownload = false
                session.finishExport()
                session.presentNextExport()
            }
            presentPendingDownload()
        }) { presented in
            switch presented {
            case .bookmark(let draft):
                BookmarkEditor(bookmark: draft.bookmark, isNew: draft.isNew, existing: { url, id in
                    store.existing(for: url, excluding: id)
                }) { bookmark in
                    if saveBookmark(bookmark) { return nil }
                    let error = store.errorMessage ?? "Please try again."
                    store.errorMessage = nil
                    return error
                }
            case .download(let export):
                DownloadSavePicker(url: export.url) { sheet = nil }
                    .ignoresSafeArea()
                    .interactiveDismissDisabled()
            case .diagnostics(let target):
                DiagnosticsSheet(url: target.url)
            case .certificate(let issue):
                NavigationStack {
                    CertificateDetailsView(issue: issue)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } } }
                }
                .presentationDetents([.medium, .large])
            case .response(let response):
                NavigationStack {
                    ResponseDetailsView(response: response)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } } }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .onChange(of: offerToSavePasswords) { _, enabled in
            if !enabled { session.passwordOffer = nil }
        }
        .alert("Save Password?", isPresented: Binding(
            get: {
                noticeAccepted && scenePhase == .active && sheet == nil && !showingSettings &&
                !showingInfo && !editingAddress && !showingTabs && renaming == nil &&
                session.passwordOffer != nil && session.message == nil &&
                store.errorMessage == nil && devices.errorMessage == nil
            },
            set: { if !$0 { session.passwordOffer = nil } }
        ), presenting: session.passwordOffer) { offer in
            Button("Save") { session.savePassword(offer) }
            Button("Not Now", role: .cancel) { session.passwordOffer = nil }
        } message: { offer in
            Text("Save the password for \(offer.username.isEmpty ? "this login" : offer.username) at \(offer.origin.label) in this device’s Keychain? Save replaces any saved password for this username and address. Not Now keeps the saved password unchanged.")
        }
        .alert("LAN Browser", isPresented: Binding(
            get: { sheet == nil && (session.message != nil || store.errorMessage != nil || devices.errorMessage != nil) },
            set: { if !$0 { clearMessages() } }
        )) {
            Button("OK", role: .cancel) { clearMessages() }
        } message: {
            Text(session.message ?? store.errorMessage ?? devices.errorMessage ?? "")
        }
    }

    /// Each bookmark’s host and port, also at the IP it was last seen at, so discovery can skip
    /// web servers already saved.
    private var bookmarkedEndpoints: Set<String> {
        Set(store.bookmarks.compactMap { BrowserAddress.parse($0.url) }.flatMap { url in
            ServiceCatalog.endpointKeys(for: url, address: url.host.flatMap(devices.address(for:)))
        })
    }

    /// The other way to open a row, offered in its long-press menu.
    private var alternateOpenTitle: String { openPreference == .newTab ? "Open in Current Tab" : "Open in New Tab" }

    private func openAlternate(_ input: String) {
        editingAddress = false
        addressFocused = false
        session.openFromList(input, newTab: openPreference != .newTab)
    }

    private var bookmarksHome: some View {
        List {
                if !network.isEnabled && !network.cardDismissed {
                    Section {
                        LocalNetworkCard(turnOn: { network.isEnabled = true }, notNow: { network.cardDismissed = true })
                    }
                }
                Section {
                    // A row rather than an overlay, so it scrolls with the card and footers and never covers them.
                    if store.bookmarks.isEmpty {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "bookmark").font(.title2).foregroundStyle(.tint).frame(width: 30)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("No Bookmarks Yet").font(.headline)
                                Text(network.isEnabled ? "Tap + to save a web address, or add one from On This Network below." : "Tap + to save a web address.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                    ForEach(store.bookmarks) { bookmark in
                        Button {
                            openBookmark(bookmark.url)
                        } label: {
                            HStack(spacing: 14) {
                                SiteIcon(data: bookmark.faviconPNG)
                                    .frame(width: 30)
                                    .overlay(alignment: .bottomTrailing) {
                                        if network.isEnabled, !Bookmark.isWiFiSignIn(bookmark.url) { StatusDot(state: network.status[bookmark.id]) }
                                    }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(bookmark.title).font(.headline).foregroundStyle(.primary)
                                    Text(BrowserAddress.parse(bookmark.url).map { devices.label(for: $0) } ?? bookmark.url)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading) {
                            Button("Edit", systemImage: "pencil") {
                                sheet = .bookmark(BookmarkDraft(bookmark: bookmark, isNew: false))
                            }.tint(.blue)
                        }
                        .contextMenu {
                            Button(alternateOpenTitle, systemImage: "plus.square.on.square") { openAlternate(bookmark.url) }
                            Button("Edit Bookmark", systemImage: "pencil") {
                                sheet = .bookmark(BookmarkDraft(bookmark: bookmark, isNew: false))
                            }
                            if let url = BrowserAddress.parse(bookmark.url) {
                                Button("Check Connection", systemImage: "stethoscope") {
                                    sheet = .diagnostics(DiagnosticsTarget(url: url))
                                }
                                if let host = url.host {
                                    Button("Rename Device…", systemImage: "character.cursor.ibeam") { rename(host) }
                                }
                            }
                        }
                    }
                    .onDelete(perform: store.delete)
                    .onMove(perform: store.move)
                } footer: {
                    Text("Home services and captive-portal login pages, one tap away. A plain-HTTP bookmark such as Wi-Fi Sign-In lets hotel and cafe Wi-Fi show its sign-in screen. Swipe right on a bookmark to edit it, or touch and hold for more options.")
                }
                // Below the bookmarks, so arriving results never push saved rows out from under a tap.
                if network.isEnabled {
                    DiscoveredSection(
                        network: network,
                        bookmarked: bookmarkedEndpoints,
                        label: { devices.label(for: $0.url, address: $0.address) },
                        open: { openBookmark($0.url.absoluteString) },
                        alternateOpen: (alternateOpenTitle, { openAlternate($0.url.absoluteString) }),
                        save: { service in
                            if let existing = store.existing(for: service.url.absoluteString) {
                                sheet = .bookmark(BookmarkDraft(bookmark: existing, isNew: false))
                            } else {
                                _ = saveBookmark(Bookmark(title: service.name, url: service.url.absoluteString, faviconPNG: service.faviconPNG))
                            }
                        },
                        rename: { if let host = $0.url.host { rename(host) } },
                        choosingScan: $choosingScan
                    )
                }
            }
            .refreshable {
                guard network.isEnabled else { return }
                await network.recheck()
                if !network.isSearching { choosingScan = true }
            }
    }

    @ViewBuilder private var loadingIndicator: some View {
        if tab.isLoading && !tab.showingStartPage {
            ProgressView(value: tab.progress).tint(.blue)
                .accessibilityLabel("Page loading")
        }
    }

    /// Any main-page answer other than 200 is shown, since an error page can be blank.
    @ViewBuilder private var responseBanner: some View {
        if !tab.showingStartPage, tab.pageError == nil, let response = tab.response,
           response.statusCode != 200, response.id != hiddenResponse {
            ResponseBanner(response: response) {
                sheet = .response(response)
            } diagnose: {
                if let url = URL(string: response.url) { sheet = .diagnostics(DiagnosticsTarget(url: url)) }
            } dismiss: {
                hiddenResponse = response.id
            }
            .stripBeforeFold(fold)
        }
    }

    @ViewBuilder private var downloadIndicator: some View {
        if session.activeDownloadCount > 0 {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Downloading \(session.activeDownloadCount == 1 ? "file" : "\(session.activeDownloadCount) files")…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 8)
        }
    }

    private var returnsToPage: Bool { tab.showingStartPage && !tab.address.isEmpty }

    /// A page opened from the list shows a Done button that returns to the list.
    private var showsDone: Bool { !tab.showingStartPage && tab.listOrigin != nil }

    private var listPageTitle: String? {
        guard showsDone else { return nil }
        // A title, not an address to copy, so `%20` reads as a space.
        guard tab.title.isEmpty else { return tab.title }
        return tab.address.removingPercentEncoding ?? tab.address
    }

    @ToolbarContentBuilder private var browserToolbar: some ToolbarContent {
        if usesTopBar {
            ToolbarItemGroup(placement: .topBarLeading) {
                if showsDone { doneButton }
                backButton
                forwardButton
                if tab.showingStartPage { EditButton().disabled(store.bookmarks.isEmpty) }
            }
            ToolbarItem(placement: .principal) { addressField }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if tab.showingStartPage {
                    Button("Add Bookmark", systemImage: "plus") { newBookmark() }
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                } else {
                    reloadButton
                    pageInfoButton
                }
                bookmarksMenu
                tabsMenu
            }
        } else {
            if showsDone {
                ToolbarItem(placement: .topBarLeading) { doneButton }
            }
            if tab.showingStartPage {
                ToolbarItem(placement: .topBarLeading) { EditButton().disabled(store.bookmarks.isEmpty) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Bookmark", systemImage: "plus") { newBookmark() }
                }
            }
            if controlsInSideStrip {
                sideStripItems
            }
            if !usesCompactBottomBar {
                ToolbarItemGroup(placement: .bottomBar) {
                    backButton
                    forwardButton
                    // A plain button (not an inline text field) so it still works when the
                    // system moves the toolbar into the iPhone Duo's side strip.
                    Button("Address", systemImage: tab.address.hasPrefix("https:") ? "lock" : "network") {
                        editAddress()
                    }
                    reloadButton
                    pageInfoButton
                    bookmarksMenu
                    tabsMenu
                }
            }
        }
    }

    private var compactBottomBar: some View {
        glassBar(inSideStrip: controlsInSideStrip) { compactAddressButton }
    }

    /// If the strip runs short, the system moves the lowest-priority items into its overflow menu.
    @ToolbarContentBuilder private var sideStripItems: some ToolbarContent {
        if #available(iOS 27.0, *) {
            ToolbarItemGroup(placement: .bottomBar) {
                backButton
                forwardButton
            }
            .visibilityPriority(.high)
            ToolbarItemGroup(placement: .bottomBar) {
                reloadButton
                pageInfoButton
                bookmarksMenu
                // The bookmark list already puts Settings in the strip from its top bar.
                if !tab.showingStartPage {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                }
            }
            .visibilityPriority(.low)
            ToolbarItem(placement: .bottomBar) { tabsMenu }
                .visibilityPriority(.high)
        }
    }

    /// The bar below a side-to-side fold: the address is edited in place, and the keyboard
    /// can be put away without reaching up to the page.
    private var foldBar: some View {
        glassBar {
            foldAddressField
        } trailing: {
            Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { hideKeyboard() }
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    private func glassBar<Address: View, Trailing: View>(
        inSideStrip: Bool = false,
        @ViewBuilder address: () -> Address,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if !inSideStrip {
                    backButton
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: .circle)
                }

                HStack(spacing: 0) {
                    pageMenu
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())

                    address()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())

                    // As in Safari, typing an address gives the field Reload’s room.
                    if !inSideStrip && !(split != nil && addressFocused) {
                        reloadButton
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular.interactive(), in: .capsule)

                if !inSideStrip {
                    tabsMenu
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: .circle)
                }

                trailing()
            }
            .tint(.primary)
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
        }
    }

    private var compactAddressLabel: String {
        if tab.showingStartPage { return "Enter Address" }
        return BrowserAddress.displayHost(tab.address) ?? (tab.address.isEmpty ? "Enter Address" : tab.address)
    }

    private var compactAddressButton: some View {
        Button {
            editAddress()
        } label: {
            HStack(spacing: 5) {
                if !tab.showingStartPage && tab.certificateIssue != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                } else if !tab.showingStartPage && tab.address.hasPrefix("https:") {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(compactAddressLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(tab.showingStartPage ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel(tab.showingStartPage ? "Enter Address" : "Address, \(compactAddressLabel)")
    }

    private var foldAddressField: some View {
        HStack(spacing: 5) {
            Image(systemName: tab.address.hasPrefix("https:") ? "lock.fill" : "network")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Address · wifi.makesmart.ai", text: $addressInput, selection: $addressSelection)
                .font(.subheadline.weight(.medium))
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit { open(addressInput) }
                .accessibilityLabel("Web address")
                // Address chosen from the toolbar: the field appears with the split, then takes focus.
                .onAppear { if inlineAddress { addressFocused = true } }
                // Selected, so typing replaces the current address.
                .onChange(of: addressFocused) { _, focused in
                    if focused { addressSelection = TextSelection(range: addressInput.startIndex..<addressInput.endIndex) }
                }
        }
        .padding(.horizontal, 6)
    }

    private var pageMenu: some View {
        Menu {
            Button(returnsToPage ? "Return to Page" : "Bookmarks",
                   systemImage: returnsToPage ? "arrow.uturn.backward" : "book") {
                editingAddress = false
                addressFocused = false
                tab.showingStartPage = !returnsToPage
            }
            Button("Add Bookmark", systemImage: "bookmark") { newBookmark() }
                .disabled(tab.address.isEmpty)
            Divider()
            Button("Forward", systemImage: "chevron.right") { tab.forward() }
                .disabled(!tab.canGoForward || tab.showingStartPage)
            Button("Page Info", systemImage: "info.circle") { showingInfo = true }
                .disabled(tab.showingStartPage || tab.address.isEmpty)
            Divider()
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
        } label: {
            Label("Menu", systemImage: "line.3.horizontal")
        }
    }

    private var backButton: some View {
        Button(session.returnsToList(tab) ? "Back to List" : "Back", systemImage: "chevron.left") { session.goBack(tab) }
            .disabled(!(tab.canGoBack || tab.listOrigin != nil) || tab.showingStartPage)
    }

    private var doneButton: some View {
        Button("Done") { session.returnToList(from: tab) }
            .fontWeight(.semibold)
    }

    private var forwardButton: some View {
        Button("Forward", systemImage: "chevron.right") { tab.forward() }
            .disabled(!tab.canGoForward || tab.showingStartPage)
    }

    private var reloadButton: some View {
        Button(tab.isLoading ? "Stop Loading" : "Reload", systemImage: tab.isLoading ? "xmark" : "arrow.clockwise") {
            tab.reloadOrStop()
        }
        .disabled(tab.showingStartPage || tab.address.isEmpty)
    }

    private var pageInfoButton: some View {
        Button("Page Info", systemImage: "info.circle") { showingInfo = true }
            .disabled(tab.showingStartPage || tab.address.isEmpty)
    }

    /// Tap toggles bookmarks; touch and hold offers Add Bookmark, as in Safari.
    private var bookmarksMenu: some View {
        Menu {
            Button("Add Bookmark", systemImage: "bookmark") { newBookmark() }
                .disabled(tab.address.isEmpty)
        } label: {
            Label(returnsToPage ? "Return to Page" : "Bookmarks", systemImage: returnsToPage ? "arrow.uturn.backward" : "book")
        } primaryAction: {
            editingAddress = false
            addressFocused = false
            tab.showingStartPage = !returnsToPage
        }
    }

    private var tabsMenu: some View {
        Menu {
            Button("New Tab", systemImage: "plus.square.on.square") { session.newTab() }
            Button("Close Tab", systemImage: "xmark", role: .destructive) { session.close(tab) }
        } label: {
            Label("Tabs", systemImage: "square.on.square")
                .accessibilityValue("\(session.tabs.count) open")
        } primaryAction: {
            showTabs()
        }
    }

    /// The inline address field of the top bar, used in place of the address sheet.
    private var addressField: some View {
        HStack(spacing: 6) {
            Image(systemName: tab.address.hasPrefix("https:") ? "lock" : "network")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Address · wifi.makesmart.ai", text: $addressInput)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit { open(addressInput) }
                .accessibilityLabel("Web address")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        .frame(minWidth: 240, idealWidth: 520, maxWidth: 640)
    }

    private var browserActions: BrowserActions {
        BrowserActions(
            enabled: noticeAccepted && sheet == nil && !editingAddress && !showingInfo && !showingSettings && !showingTabs,
            canGoBack: (tab.canGoBack || tab.listOrigin != nil) && !tab.showingStartPage,
            canGoForward: tab.canGoForward && !tab.showingStartPage,
            hasPage: !tab.showingStartPage && !tab.address.isEmpty,
            isLoading: tab.isLoading
        ) { command in perform(command) }
    }

    private func perform(_ command: BrowserCommand) {
        switch command {
        case .openAddress: editAddress()
        case .newTab: session.newTab()
        case .closeTab: session.close(tab)
        case .reload: if !tab.isLoading { tab.reloadOrStop() }
        case .stop: if tab.isLoading { tab.reloadOrStop() }
        case .back: session.goBack(tab)
        case .forward: tab.forward()
        case .addBookmark: newBookmark()
        case .showTabs: showTabs()
        case .settings: showingSettings = true
        }
    }

    private func editAddress() {
        if usesTopBar {
            addressFocused = true
        } else if fold?.isHorizontal == true {
            inlineAddress = true
        } else {
            editingAddress = true
        }
    }

    private func hideKeyboard() {
        addressFocused = false
        inlineAddress = false
        tab.webView.endEditing(true)
    }

    private func showTabs() {
        Task {
            await tab.captureSnapshot()
            showingTabs = true
        }
    }

    private func open(_ input: String) {
        if session.open(input, newTab: false) {
            addressInput = tab.address
            editingAddress = false
            addressFocused = false
        }
    }

    private func openBookmark(_ input: String) {
        editingAddress = false
        addressFocused = false
        session.openBookmark(input)
    }

    private func rename(_ host: String) {
        renaming = DeviceRename(host: host, name: devices.customName(for: host) ?? devices.name(for: host))
    }

    private func clearMessages() {
        session.message = nil
        store.errorMessage = nil
        devices.errorMessage = nil
    }

    private func presentPendingDownload() {
        guard sheet == nil, let export = session.export else { return }
        exportingDownload = true
        sheet = .download(export)
    }

    private var firstScanActive: Bool {
        noticeAccepted && tab.showingStartPage && scenePhase == .active && sheet == nil
            && !showingSettings && !editingAddress && !showingInfo && !showingTabs
    }

    private func saveBookmark(_ bookmark: Bookmark) -> Bool {
        guard store.save(bookmark) else { return false }
        guard let saved = store.bookmarks.first(where: { $0.id == bookmark.id }), saved.faviconPNG == nil,
              !Bookmark.isWiFiSignIn(saved.url), let url = BrowserAddress.parse(saved.url) else { return true }
        Task {
            if let png = await FaviconLoader.shared.load(url) {
                store.updateFavicon(png, id: saved.id, url: saved.url)
            }
        }
        return true
    }

    private func addSignInBookmark() {
        guard store.existing(for: Bookmark.wifiSignIn.url) == nil else { return }
        _ = saveBookmark(.wifiSignIn)
    }

    private func newBookmark() {
        editingAddress = false
        let onPage = !tab.showingStartPage
        if onPage, let existing = store.existing(for: tab.address) {
            sheet = .bookmark(BookmarkDraft(bookmark: existing, isNew: false))
        } else {
            sheet = .bookmark(BookmarkDraft(bookmark: Bookmark(title: onPage ? tab.title : "", url: onPage ? tab.address : ""), isNew: true))
        }
    }
}

enum BrowserLayout {
    /// iPad, and the Mac running the iPad app, get a Safari-style top bar at full width. Every iPhone,
    /// even an unfolded iPhone Duo, keeps the bottom toolbar so the system can move it into the side strip.
    /// Reads the idiom from the view’s traits (`\.interfaceIdiom`), not from `UIDevice`.
    static func usesTopBar(idiom: UIUserInterfaceIdiom, sizeClass: UserInterfaceSizeClass?) -> Bool {
        idiom == .pad && sizeClass == .regular
    }

    /// Compact-width screens (standard iPhones and narrow iPad Slide Over / Split View) use a
    /// Safari-style compact bottom bar so Tabs and the menu never spill into an overflow button.
    static func usesCompactBottomBar(idiom: UIUserInterfaceIdiom, sizeClass: UserInterfaceSizeClass?) -> Bool {
        !usesTopBar(idiom: idiom, sizeClass: sizeClass) && sizeClass == .compact
    }
}

enum BrowserCommand {
    case openAddress, newTab, closeTab, reload, stop, back, forward, addBookmark, showTabs, settings
}

/// What the menu bar and keyboard shortcuts can do in the browser window right now.
struct BrowserActions {
    /// False while a sheet or the tab overview covers the browser.
    var enabled: Bool
    var canGoBack: Bool
    var canGoForward: Bool
    var hasPage: Bool
    var isLoading: Bool
    var perform: @MainActor (BrowserCommand) -> Void
}

// A hand-written key rather than @Entry: CodeQL's traced Swift build can't load macro plugins.
private struct BrowserActionsKey: FocusedValueKey {
    typealias Value = BrowserActions
}

extension FocusedValues {
    var browserActions: BrowserActions? {
        get { self[BrowserActionsKey.self] }
        set { self[BrowserActionsKey.self] = newValue }
    }
}

/// Reports whether the hinge is partially open, on systems that report the hinge.
private struct HingeWatch: ViewModifier {
    let changed: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                changed(context.hinge?.status == .partiallyOpen)
            }
        } else {
            content
        }
    }
}

/// Where the page ends and the bar below a side-to-side fold starts, in content coordinates.
private struct FoldSplit {
    static let barHeight: CGFloat = 44
    static let gap: CGFloat = 8
    var pageHeight: CGFloat
    var barTop: CGFloat
}

private extension View {
    /// A strip’s text and buttons stay before a fold that runs top to bottom, while its
    /// background still spans the page.
    func stripBeforeFold(_ fold: Fold?) -> some View {
        leadingOfFold(fold)
            .background(Color(uiColor: .secondarySystemBackground))
            .overlay(alignment: .bottom) { Divider() }
    }
}

private struct DeviceRename {
    let host: String
    var name: String
}

private struct ToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(minWidth: 44, minHeight: 44)
            .opacity(configuration.isPressed ? 0.45 : 1)
    }
}

private struct AddressEntry: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var text: String
    let go: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("Address · wifi.makesmart.ai", text: $text)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit(go)
                    .accessibilityLabel("Web address")
            }
            .navigationTitle("Web Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Go", action: go) }
            }
        }
        .presentationDetents([.medium])
        .onAppear { focused = true }
    }
}

private struct PageInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let info: PageInfo
    @ObservedObject var devices: DeviceStore
    /// Native lookups run only with Local Network Features on, so this sheet never triggers the prompt by itself.
    let lookUp: Bool
    let addBookmark: () -> Void
    @ViewState private var copied = false
    @ViewState private var deviceName = ""

    private var deviceDetail: String {
        let record = devices.records[DeviceStore.key(info.host)]
        let other = DeviceStore.isIPAddress(info.host) ? record?.hostname : record?.address
        return [info.host, other].compactMap { $0 }
            .map { DeviceStore.endpointLabel(host: $0, port: info.port ?? (info.isEncrypted ? 443 : 80)) }
            .joined(separator: " · ")
    }

    private var connection: (text: String, symbol: String, color: Color) {
        if info.certificateIssue != nil { return ("Encrypted (HTTPS), but the certificate isn’t trusted", "exclamationmark.circle.fill", .red) }
        if info.isFullySecure { return ("Encrypted (HTTPS)", "lock.fill", .green) }
        if info.isEncrypted { return ("HTTPS with insecure content on the page", "lock.trianglebadge.exclamationmark", .orange) }
        return ("Not encrypted (HTTP). Traffic on your network can be read.", "lock.open.fill", .orange)
    }

    var body: some View {
        NavigationStack {
            List {
                if !info.host.isEmpty {
                    Section {
                        TextField(devices.name(for: info.host), text: $deviceName)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { devices.rename(info.host, to: deviceName) }
                            .accessibilityLabel("Device name")
                        Text(deviceDetail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    } header: { Text("Device") } footer: {
                        Text("Shown for every bookmark on this device. Leave it empty to use the default name.")
                    }
                }
                Section("Address") {
                    Text(info.url).font(.callout.monospaced()).textSelection(.enabled)
                    Button(copied ? "Copied" : "Copy Address", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = info.url
                        copied = true
                    }
                    Button("Add Bookmark", systemImage: "bookmark", action: addBookmark)
                }
                if let response = info.response {
                    Section("Response") {
                        LabeledContent("Status") { Text(response.statusLine).monospaced() }
                        LabeledContent("Method", value: response.method)
                        if let type = response.header("Content-Type") { LabeledContent("Content-Type", value: type) }
                        if let length = response.header("Content-Length") { LabeledContent("Content-Length", value: length) }
                        if let server = response.header("Server") { LabeledContent("Server", value: server) }
                        NavigationLink("All Response Headers (\(response.headers.count))") { ResponseDetailsView(response: response) }
                    }
                }
                Section("Connection") {
                    Label(connection.text, systemImage: connection.symbol).foregroundStyle(connection.color)
                    if let trusted = info.certificateTrusted {
                        LabeledContent("Certificate", value: trusted ? "Trusted" : "Not trusted")
                    }
                    if let subject = info.certificateSubject { LabeledContent("Issued to", value: subject) }
                    if let issuer = info.certificateIssuer { LabeledContent("Issued by", value: issuer) }
                    if let issue = info.certificateIssue {
                        NavigationLink("Show Certificate") { CertificateDetailsView(issue: issue) }
                    }
                }
                Section("Page") {
                    if !info.title.isEmpty { LabeledContent("Title", value: info.title) }
                    LabeledContent("Host", value: DeviceStore.endpointLabel(host: info.host, port: info.port ?? (info.isEncrypted ? 443 : 80)))
                    LabeledContent("Port", value: info.port.map(String.init) ?? "Default (\(info.isEncrypted ? 443 : 80))")
                    LabeledContent("Protocol", value: info.scheme)
                }
                if let url = URL(string: info.url), DiagnosticTarget(url: url) != nil {
                    Section {
                        NavigationLink {
                            DiagnosticsView(url: url)
                        } label: {
                            Label("Why Can’t I Connect?", systemImage: "stethoscope")
                        }
                    } footer: {
                        Text("Checks Wi-Fi, Local Network access, name lookup, the port, and whether the server answers.")
                    }
                }
            }
            .navigationTitle("Page Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            guard !info.host.isEmpty else { return }
            deviceName = devices.customName(for: info.host) ?? ""
            guard lookUp else { return }
            let sighting = await NetworkProbe.sighting(of: info.host, reverseLookup: true)
            devices.record(address: sighting.address, hostname: sighting.hostname, for: info.host)
        }
        .onDisappear {
            if !info.host.isEmpty, deviceName != (devices.customName(for: info.host) ?? "") {
                devices.rename(info.host, to: deviceName)
            }
        }
    }
}

private struct BrowserWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct BookmarkEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ViewState var bookmark: Bookmark
    @ViewState var isNew: Bool
    let existing: (String, UUID) -> Bookmark?
    let save: (Bookmark) -> String?
    @ViewState private var saveError: String?
    @ViewState private var showingExisting = false

    private var parsedURL: URL? { BrowserAddress.parse(bookmark.url) }
    private var valid: Bool { parsedURL != nil && !bookmark.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("e.g. Home Server", text: $bookmark.title)
                        .textInputAutocapitalization(.never)
                }
                Section {
                    TextField("e.g. 192.168.1.20:8080", text: $bookmark.url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("Bookmark address")
                } header: { Text("Address") } footer: {
                    Text("Addresses without http:// or https:// use HTTP. Saving may contact this site for its icon, even with Local Network Features off.")
                    if showingExisting { Text("This address is already bookmarked. You’re editing the existing bookmark.") }
                }
            }
            .navigationTitle(isNew ? "Add Bookmark" : "Edit Bookmark")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Couldn’t Save Bookmark", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "Please try again.") }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let parsedURL else { return }
                        if isNew, let saved = existing(parsedURL.absoluteString, bookmark.id) {
                            bookmark = saved
                            isNew = false
                            showingExisting = true
                            return
                        }
                        bookmark.url = parsedURL.absoluteString
                        bookmark.title = bookmark.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let error = save(bookmark) { saveError = error }
                        else { dismiss() }
                    }.disabled(!valid)
                }
            }
        }
    }
}

private struct DownloadSavePicker: UIViewControllerRepresentable {
    let url: URL
    let completion: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: () -> Void
        init(completion: @escaping () -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion() }
    }
}
