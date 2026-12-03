import SwiftUI
import UIKit
import AVFoundation
import CoreLocation
import UniformTypeIdentifiers

@MainActor
final class BusinessModel: ObservableObject {
    @Published var memberships: [CompanyMembership] = []
    @Published var selected: String?
    @Published var loading = false
    @Published var error: String?
    private var generation = UUID()

    func load(_ session: Session, selecting: String? = nil) async {
        let request = UUID(); generation = request
        // Remove the old company's entire navigation tree before any await.
        selected = nil; error = nil; loading = true
        defer { if generation == request { loading = false } }
        do {
            let account = try await session.business { api, token in try await api.companies(accessToken: token, membership: selecting) }
            guard generation == request else { return }
            memberships = account.memberships
            selected = account.companyContext?.membershipId
        } catch is CancellationError { }
        catch {
            guard generation == request else { return }
            memberships = []
            self.error = (error as? APIError)?.message ?? "Company access could not be loaded. Check your connection and retry."
        }
    }
}

struct BusinessHome: View {
    @ObservedObject var session: Session
    let identity: Identity
    @StateObject private var model = BusinessModel()

    var body: some View {
        Group {
            if let membership = model.selected {
                CompanyHome(session: session, identity: identity, membership: membership, memberships: model.memberships, select: { id in
                    Task { await model.load(session, selecting: id) }
                }).id(membership)
            } else {
                NavigationStack {
                    List {
                        Section("Company access") {
                            if model.loading { ProgressView("Loading companies…") }
                            else if let error = model.error {
                                Text(error); Button("Retry") { Task { await model.load(session) } }
                            } else {
                                Text(model.memberships.isEmpty ? "No company is linked to this account. Contact your administrator." : "Select a company to continue.")
                                ForEach(model.memberships) { membership in
                                    Button(membership.companyName ?? "Company") { Task { await model.load(session, selecting: membership.id) } }
                                        .disabled(!membership.available)
                                }
                            }
                        }
                        NavigationLink("Account requests and terms") { NativeAccountLifecycle(session:session,membership:"") }
                        Button("Sign out", role: .destructive) { Task { await session.signOut() } }
                    }.workspaceSurface().navigationTitle("EzBoss")
                }
            }
        }.task { await model.load(session) }
    }
}

// Semantic tokens shared by every authenticated native surface.
enum WorkspaceDesign {
    static let primary = Color(red: 194/255, green: 65/255, blue: 12/255)
    static let orange = Color(red: 234/255, green: 88/255, blue: 12/255)
    static let canvas = Color(red: 249/255, green: 250/255, blue: 251/255)
    static let navy = Color(red: 15/255, green: 23/255, blue: 42/255)
    static let raised = Color(red: 30/255, green: 41/255, blue: 59/255)
    static func accent(_ category: String) -> Color {
        switch category {
        case "labor": return Color(red: 126/255, green: 34/255, blue: 206/255)
        case "tools": return Color(red: 29/255, green: 78/255, blue: 216/255)
        case "equipment": return Color(red: 21/255, green: 128/255, blue: 61/255)
        default: return primary
        }
    }
}

private struct WorkspaceHeader: View {
    let title: String
    let subtitle: String
    var accent: Color = WorkspaceDesign.primary
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.largeTitle.bold())
            Text(subtitle).font(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [accent, accent.opacity(0.92)], startPoint: .leading, endPoint: .trailing))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

private enum WorkspacePage: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard", estimates = "Estimates", projects = "Projects", inventory = "Inventory"
    case collections = "Collections", workOrders = "Work Orders", claims = "Claims", finances = "Finances", purchasing = "Purchasing", people = "People", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .estimates: return "doc.text"
        case .claims: return "wrench.and.screwdriver"
        case .projects: return "building.2"
        case .inventory: return "shippingbox"
        case .collections: return "square.stack"
        case .workOrders: return "checklist"
        case .finances: return "dollarsign.circle"
        case .purchasing: return "cart"
        case .people: return "person.2"
        case .settings: return "gearshape"
        }
    }
}

private struct CompanyHome: View {
    @ObservedObject var session: Session
    let identity: Identity
    let membership: String
    let memberships: [CompanyMembership]
    let select: (String) -> Void
    @State private var profileFirstName: String?
    @State private var page: WorkspacePage = .dashboard
    @State private var drawer = false
    @State private var packingStart: Date?
    @State private var inventoryActivated = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var allowedPages: Set<String> = []
    @State private var canWriteProjects = false
    @State private var canDeleteProjects = false
    @State private var canWriteProjectDocuments = false
    @State private var canDeleteProjectDocuments = false
    @State private var canReadClaims = false
    @State private var accessError: String?
    @State private var accessLoaded = false
    @State private var path = NavigationPath()
    @AccessibilityFocusState private var menuFocused: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    private var company: String { memberships.first { $0.id == membership }?.companyName ?? "Company" }
    var body: some View {
        ZStack(alignment: .leading) {
            NavigationStack(path: $path) {
                Group {
                    if !accessLoaded { ProgressView("Loading workspace access…") }
                    else if canOpen(page) { destination }
                    else {
                        VStack(spacing: 16) {
                            Text(accessError ?? "This page is unavailable for your account.")
                            Button("Retry workspace access") { Task { await loadAccess() } }
                        }.padding(24)
                    }
                }
                    .navigationDestination(for: LinkedProjectRoute.self) { route in
                        if canOpen(.projects) {
                            NativeBusinessRecords(session: session, membership: membership, project: true,
                                                  canWriteProjects: canWriteProjects, canDeleteProjects: canDeleteProjects,
                                                  canWriteProjectDocuments: canWriteProjectDocuments, canDeleteProjectDocuments: canDeleteProjectDocuments, initialProjectID: route.id)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { drawer = true } label: { Image(systemName: "line.3.horizontal").frame(minWidth: 44, minHeight: 44) }
                                .accessibilityLabel("Open navigation").accessibilityFocused($menuFocused)
                        }
                        ToolbarItem(placement: .principal) { Text(company).font(.headline).lineLimit(1) }
                    }
            }
            .environment(\.canViewEstimateProject, canOpen(.projects))
            .accessibilityHidden(drawer)
            if drawer {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { dismissDrawer() }
                            .accessibilityLabel("Dismiss navigation").accessibilityAddTraits(.isButton)
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(identity.displayName ?? "EzBoss").font(.headline)
                                    Text(company).font(.subheadline)
                                    Text(identity.roleName ?? "Account").font(.caption)
                                }
                                Spacer()
                                Button { dismissDrawer() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Close navigation")
                            }.padding(16).background(WorkspaceDesign.raised).clipShape(RoundedRectangle(cornerRadius: 12))
                            ScrollView {
                                VStack(spacing: 4) {
                                    ForEach(WorkspacePage.allCases.filter { $0 != .settings && canOpen($0) }) { item in drawerRow(item) }
                                }
                            }
                            Menu("Switch company") {
                                ForEach(memberships.filter(\.available)) { item in
                                    Button(item.companyName ?? "Company") { dismissDrawer(); select(item.id) }
                                }
                            }.frame(minHeight: 44)
                            drawerRow(.settings)
                            Button("Sign Out", role: .destructive) { Task { await session.signOut() } }.frame(minHeight: 44)
                        }
                        .padding(16).frame(width: min(320, geometry.size.width * 0.86), height: geometry.size.height)
                        .background(WorkspaceDesign.navy).foregroundStyle(.white)
                        .accessibilityAddTraits(.isModal)
                    }
                }
            }
        }
        .tint(WorkspaceDesign.primary)
        .environment(\.defaultMinListRowHeight, 48)
        .task { await loadAccess() }
        .task(id: packingStart) {
            guard let start = packingStart else { return }
            let remaining = max(0, InventoryPackingIcon.duration + start.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, packingStart == start else { return }
            finishInventoryPlayback()
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { finishInventoryPlayback() }
        }
    }
    private func canOpen(_ item: WorkspacePage) -> Bool {
        if item == .settings { return true }
        if item == .people { return allowedPages.contains("clients") || allowedPages.contains("employees") }
        if item == .claims { return canReadClaims && allowedPages.contains("estimates") }
        return allowedPages.contains(item == .workOrders ? "work-orders" : item == .finances ? "finances" : item.rawValue.lowercased())
    }
    private func loadAccess() async {
        accessLoaded = false; accessError = nil; allowedPages = []; canWriteProjects = false; canDeleteProjects = false; canWriteProjectDocuments = false; canDeleteProjectDocuments = false; canReadClaims = false
        defer { accessLoaded = true }
        do {
            let result = try await session.business { api, token in try await api.operation("account/me?membershipId=\(membership)", token: token, membership: membership) }
            guard let account = result as? [String: Any], let effective = account["effectivePermissions"] as? [String: Any], let pages = effective["pages"] as? [String: [String: Any]] else { throw APIError.invalidResponse }
            allowedPages = Set(pages.filter { $0.value["allowed"] as? Bool == true }.map(\.key))
            let capabilities = effective["capabilities"] as? [String: [String: Any]] ?? [:]
            canWriteProjects = capabilities["write:projects"]?["allowed"] as? Bool == true
            canDeleteProjects = capabilities["delete:projects"]?["allowed"] as? Bool == true
            canReadClaims = capabilities["read:estimates"]?["allowed"] as? Bool == true
            canDeleteProjectDocuments = canReadClaims &&
                capabilities["delete:estimates"]?["allowed"] as? Bool == true
            canWriteProjectDocuments = canReadClaims &&
                capabilities["write:estimates"]?["allowed"] as? Bool == true
            for key in ["inventory", "collections", "purchasing"] where capabilities["read:\(key)"]?["allowed"] as? Bool != true { allowedPages.remove(key) }
            if !["inventory-products", "inventory-tools", "inventory-equipment"].allSatisfy(allowedPages.contains) || capabilities["read:inventory"]?["allowed"] as? Bool != true { allowedPages.remove("purchasing") }
            if !canOpen(page), let first = WorkspacePage.allCases.first(where: canOpen) { page = first }
        } catch { accessError = "Workspace access could not be loaded. Retry or open Settings for account requests." }
    }
    private func dismissDrawer() {
        drawer = false
        packingStart = nil
        inventoryActivated = false
        menuFocused = true
    }
    private func finishInventoryPlayback() {
        packingStart = nil
        if inventoryActivated { dismissDrawer() }
    }
    private func inventoryHover(_ hovering: Bool) {
        if hovering {
            if !reduceMotion && packingStart == nil { packingStart = Date() }
        } else if !inventoryActivated {
            packingStart = nil
        }
    }

    private func drawerRow(_ item: WorkspacePage) -> some View {
        Button {
            page = item
            path = NavigationPath()
            if item == .inventory && !reduceMotion {
                inventoryActivated = true
                if packingStart == nil { packingStart = Date() }
            } else {
                dismissDrawer()
            }
        } label: {
            Group {
                if item == .inventory {
                    HStack(spacing: 8) {
                        InventoryPackingIcon(start: packingStart)
                        Text(item.rawValue)
                    }
                } else {
                    Label(item.rawValue, systemImage: item.icon)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
        .background(page == item ? WorkspaceDesign.primary : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityAddTraits(page == item ? .isSelected : [])
        .onHover { hovering in
            if item == .inventory { inventoryHover(hovering) }
        }
    }
    @ViewBuilder private var destination: some View {
        switch page {
        case .dashboard: dashboard
        case .estimates: DocumentBrowser(session: session, membership: membership, initialKind: "", canWriteEstimates: canWriteProjectDocuments, canOpenProjects: canOpen(.projects))
        case .claims: ClaimsWorkspace(session: session, membership: membership, canWrite: canWriteProjectDocuments)
        case .projects: NativeBusinessRecords(session: session, membership: membership, project: true, canWriteProjects: canWriteProjects, canDeleteProjects: canDeleteProjects, canWriteProjectDocuments: canWriteProjectDocuments, canDeleteProjectDocuments: canDeleteProjectDocuments)
        case .finances: NativeBusinessRecords(session: session, membership: membership, project: false, canWriteProjects: false, canDeleteProjects: false, canWriteProjectDocuments: false)
        case .inventory: inventory
        case .collections: OperationalBrowser(session: session, membership: membership, module: .collections)
        case .workOrders: OperationalBrowser(session: session, membership: membership, module: .workOrders)
        case .purchasing: OperationalBrowser(session: session, membership: membership, module: .purchasing)
        case .people: NativePeopleSettings(session: session, membership: membership, settings: false)
        case .settings:
            List {
                NavigationLink("Profile and preferences") { NativePeopleSettings(session: session, membership: membership, settings: true) }
                NavigationLink("Company invitations") { NativeInvitations(session: session, membership: membership) }
                NavigationLink("Account requests and terms") { NativeAccountLifecycle(session: session, membership: membership) }
                Button("Refresh account access") { Task { await session.restore() } }
            }.workspaceSurface().navigationTitle("Settings")
        }
    }
    private var dashboard: some View {
        List {
            WorkspaceHeader(title: "Welcome back, \(profileFirstName ?? identity.displayName?.split(separator: " ").first.map(String.init) ?? "there")!", subtitle: Date.now.formatted(date: .complete, time: .omitted))
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section {
                VStack(spacing: 12) {
                    ForEach([WorkspacePage.estimates, .workOrders].filter(canOpen)) { item in
                        Button { page = item } label: {
                            Label(item.rawValue, systemImage: item.icon)
                                .font(.title3.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                                .padding(.horizontal, 20)
                                .foregroundStyle(.white)
                                .background(WorkspaceDesign.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if canOpen(.estimates) { Section("Recent Documents") {
                DocumentResults(session: session, membership: membership, search: "", kind: nil, dashboard: true, canWriteEstimates: canWriteProjectDocuments)
            }
            }
            if canOpen(.estimates) { Section("Business documents") {
                NavigationLink("Create estimate draft") { DraftEditorView(session: session, membership: membership, id: nil) }
                NavigationLink("Invoices") { DocumentBrowser(session: session, membership: membership, initialKind: "invoice", canWriteEstimates: canWriteProjectDocuments, canOpenProjects: canOpen(.projects)) }
            }
            }
            if canOpen(.workOrders) { NativeDashboardPanel(session: session, membership: membership, kind: "schedule") }
            if canOpen(.finances) {
                NativeDashboardPanel(session: session, membership: membership, kind: "pending")
                NativeDashboardPanel(session: session, membership: membership, kind: "accumulated")
            }
            if allowedPages.contains("employees") { NativeDashboardPanel(session: session, membership: membership, kind: "personnel") }
            if canOpen(.workOrders) { Section("Field work") {
                NavigationLink("My assigned jobs") { OperationalBrowser(session: session, membership: membership, module: .assignedJobs) }
            }
            }
        }.workspaceSurface().navigationTitle("")
            .task {
                do {
                    let result = try await session.business { api, token in try await api.operation("profile", token: token, membership: membership) }
                    let name = (result as? [String: Any])?["firstName"] as? String
                    profileFirstName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if profileFirstName?.isEmpty == true { profileFirstName = nil }
                } catch { /* Keep the account name when the profile is unavailable. */ }
            }
    }
    private var inventory: some View {
        ScrollView {
            VStack(spacing: 24) {
                WorkspaceHeader(title: "Inventory", subtitle: "Materials, labor, tools and rentals")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 280 : 145), spacing: 12)], spacing: 12) {
                    ForEach(OperationalModule.allCases.filter { $0.inventory && allowedPages.contains("inventory-" + $0.rawValue) }) { module in
                        NavigationLink { OperationalBrowser(session: session, membership: membership, module: module) } label: {
                            shortcut(module == .equipment ? "Equipment & Rentals" : module.title, icon: module == .labor ? "person" : module == .tools ? "wrench" : module == .equipment ? "truck.box" : "shippingbox", accent: WorkspaceDesign.accent(module.rawValue))
                        }
                    }
                }
            }.padding(16)
        }.background(WorkspaceDesign.canvas).workspaceSurface().navigationTitle("Inventory")
    }
    private func shortcut(_ title: String, icon: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon).font(.title)
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 120, alignment: .leading).padding(16)
            .aspectRatio(textSize.isAccessibilitySize ? nil : 1, contentMode: .fit)
            .foregroundStyle(.white).background(LinearGradient(colors: [accent, accent.opacity(0.92)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private extension View {
    func workspaceSurface() -> some View {
        self.scrollContentBackground(.hidden).background(WorkspaceDesign.canvas).tint(WorkspaceDesign.primary)
    }
}

/// Independent requests preserve the other dashboard modules when one is unavailable.
private struct NativeDashboardPanel: View {
    @ObservedObject var session: Session
    let membership: String
    let kind: String
    @State private var period = "Daily"
    @State private var data: [String: Any]?
    @State private var jobs: [OperationRow] = []
    @State private var error: String?
    @State private var loading = false
    private var title: String {
        switch kind { case "schedule": return "Schedule"; case "pending": return "Pending Accounts"; case "accumulated": return "Your Accumulated"; default: return "Personnel" }
    }
    var body: some View {
        Section {
            if kind != "schedule" {
                Picker("Period", selection: $period) {
                    ForEach(["Daily", "Weekly", "Monthly"], id: \.self) { Text($0) }
                }
            }
            if loading { ProgressView("Loading \(title.lowercased())…") }
            if let error { Text(error).foregroundStyle(.secondary); Button("Retry \(title.lowercased())") { Task { await load() } } }
            if kind == "schedule" && error == nil && !loading {
                Text("Open work orders").font(.headline)
                ForEach(jobs) { row in
                    NavigationLink { OperationalDetail(session: session, membership: membership, module: .workOrders, id: row.id) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(row.title).font(.headline)
                            Text([row.text("customerName"), row.text("serviceAddress"), row.text("status")].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                if jobs.isEmpty { Text("No open work orders.") }
                Text("Calendar scheduling is available in job management.").font(.caption).foregroundStyle(.secondary)
            }
            if let data {
                if kind == "pending" {
                    let clients = data["clients"] as? [[String: Any]] ?? []
                    if clients.isEmpty { Text("No collectible balances for this period.") }
                    ForEach(Array(clients.enumerated()), id: \.offset) { _, client in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(client["name"] as? String ?? "Client").font(.headline)
                            metric("Due this period", value: client["dated"], currency: data["currency"] as? String)
                            metric("Undated / unallocated", value: client["undated"], currency: data["currency"] as? String)
                        }
                    }
                } else if kind == "accumulated" {
                    metric("Revenue · gross approved receipts", value: data["revenue"], currency: data["currency"] as? String)
                    metric("Recorded costs", value: data["costs"], currency: data["currency"] as? String)
                    metric("Profit", value: data["profit"], currency: data["currency"] as? String)
                } else if kind == "personnel" {
                    let workers = data["workers"] as? [[String: Any]] ?? []
                    if workers.isEmpty { Text("No employees or work-order workers found.") }
                    ForEach(Array(workers.enumerated()), id: \.offset) { _, worker in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(worker["name"] as? String ?? "Worker").font(.headline)
                            let metrics = worker["metrics"] as? [String: Any] ?? [:]
                            ForEach(["attendance", "late", "excused", "noCallNoShow", "tasksCompleted", "index"], id: \.self) { key in
                                LabeledContent(key.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).capitalized,
                                    value: (metrics[key] as? NSNumber).map { "\(Int($0.doubleValue.rounded()))%" } ?? "Unavailable")
                            }
                        }
                    }
                }
                if let explanation = data["explanation"] as? String { Text(explanation).font(.caption).foregroundStyle(.secondary) }
            }
        } header: {
            HStack {
                if kind != "personnel" {
                    VStack(spacing: 2) { ForEach(0..<4) { _ in Rectangle().fill(WorkspaceDesign.orange).frame(width: 4, height: 4) } }
                }
                Text(title).font(.headline)
            }.textCase(nil)
                .foregroundStyle(kind == "personnel" ? .white : WorkspaceDesign.primary)
                .padding(kind == "personnel" ? 12 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(kind == "personnel" ? WorkspaceDesign.primary : .clear)
        }
        .task(id: period) { await load() }
    }
    private func metric(_ title: String, value: Any?, currency: String?) -> some View {
        let decimal = value.flatMap { $0 is NSNull ? nil : Decimal(string: String(describing: $0), locale: Locale(identifier: "en_US_POSIX")) }
        return LabeledContent(title, value: decimal.map { $0.formatted(.currency(code: currency ?? "USD")) } ?? "Unavailable").monospacedDigit()
    }
    private func load() async {
        loading = true; error = nil; data = nil; jobs = []
        defer { loading = false }
        do {
            let zone = TimeZone.current.identifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "UTC"
            let path = kind == "schedule" ? "work-orders" : kind == "personnel" ? "dashboard-personnel?period=\(period.lowercased())" : "dashboard-accounting/\(kind)?period=\(period)&timezone=\(zone)"
            let result = try await session.business { api, token in try await api.operation(path, token: token, membership: membership) }
            if kind == "schedule" {
                jobs = try APIClient.operationRows(result).filter { !["completed", "cancelled", "canceled"].contains($0.text("status")) }
            } else {
                guard let object = result as? [String: Any] else { throw APIError.invalidResponse }
                data = object
            }
        } catch is CancellationError { }
        catch { self.error = (error as? APIError)?.message ?? "This section is unavailable. Check your connection and retry." }
    }
}

private struct CanViewEstimateProjectKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var canViewEstimateProject: Bool {
        get { self[CanViewEstimateProjectKey.self] }
        set { self[CanViewEstimateProjectKey.self] = newValue }
    }
}

private struct LinkedProjectRoute: Hashable {
    let id: String
}

private struct DocumentBrowser: View {
    @ObservedObject var session: Session
    let membership: String
    let initialKind: String
    let canWriteEstimates: Bool
    let canOpenProjects: Bool
    @State private var search = ""
    @State private var kind: String
    init(session: Session, membership: String, initialKind: String, canWriteEstimates: Bool, canOpenProjects: Bool) {
        self.session = session; self.membership = membership; self.initialKind = initialKind
        self.canWriteEstimates = canWriteEstimates
        self.canOpenProjects = canOpenProjects
        _kind = State(initialValue: initialKind)
    }
    var body: some View {
        List {
            WorkspaceHeader(title: "Estimates & Invoices", subtitle: "Manage your business documents")
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Picker("Document type", selection: $kind) {
                Text("All").tag(""); Text("Estimate").tag("estimate"); Text("Draft").tag("draft")
                Text("Invoice").tag("invoice"); Text("Change order").tag("change-order")
            }
            DocumentResults(session: session, membership: membership, search: search, kind: kind.isEmpty ? nil : kind, dashboard: false, canWriteEstimates: canWriteEstimates, canOpenProjects: canOpenProjects)
        }
        .searchable(text: $search, prompt: "Customer name")
        .workspaceSurface().navigationTitle("Documents")
    }
}

@MainActor
private final class DocumentListModel: ObservableObject {
    @Published var rows: [Document] = []
    @Published var loading = false
    @Published var error: String?
    @Published var more = false
    private var offset = 0
    private var generation = UUID()
    private var deletedIDs: Set<Int> = []

    func removeDeleted(_ id: Int) {
        deletedIDs.insert(id)
        if rows.contains(where: { $0.id == id }) { offset -= 1 }
        rows.removeAll { $0.id == id }
    }

    func load(_ session: Session, membership: String, search: String, kind: String?, reset: Bool, dashboard: Bool = false, projectID: String? = nil) async {
        if !reset && loading { return }
        let request = UUID(); generation = request
        if reset { rows = []; offset = 0; more = false }
        error = nil; loading = true
        defer { if generation == request { loading = false } }
        let next = offset
        do {
            if reset && !dashboard && !search.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
            let page = try await session.business { api, token in
                try await api.documents(accessToken: token, membership: membership, search: search, kind: kind, offset: next, dashboard: dashboard, projectID: projectID)
            }
            guard generation == request else { return }
            let active = page.filter { !deletedIDs.contains($0.id) }
            offset = next + active.count
            for row in active where !rows.contains(where: { $0.id == row.id }) { rows.append(row) }
            more = !dashboard && page.count == 25
        } catch is CancellationError { }
        catch {
            guard generation == request else { return }
            // A permission failure must remove even previously loaded protected rows.
            if let apiError = error as? APIError, [.accessDenied, .expiredSession, .companySelection].contains(apiError) { rows = []; more = false }
            self.error = (error as? APIError)?.message ?? "Documents could not be loaded. Check your connection and retry."
        }
    }
}

private struct EstimateProjectShortcut: View {
    let id: String
    let projectLabel: String
    @State private var hovering = false

    var body: some View {
        NavigationLink(value: LinkedProjectRoute(id: id)) {
            Image(systemName: "folder")
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 44)
                .background(WorkspaceDesign.orange, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(projectLabel.isEmpty ? "Open linked project" : "Open project \(projectLabel)")
        .onHover { hovering = $0 }
        .overlay(alignment: .topLeading) {
            if hovering {
                Text(projectLabel.isEmpty ? "Project" : "Project \(projectLabel)")
                    .font(.caption)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .frame(maxWidth: 240, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: true)
                    .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 4))
                    .alignmentGuide(.top) { dimensions in dimensions[.bottom] + 4 }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .zIndex(hovering ? 1 : 0)
    }
}

private struct DocumentResults: View {
    @ObservedObject var session: Session
    let membership: String
    let search: String
    let kind: String?
    let dashboard: Bool
    let canWriteEstimates: Bool
    var projectID: String? = nil
    var canOpenProjects = false
    var canDelete = false
    var deleteSuccess: Binding<String?> = .constant(nil)
    @StateObject private var model = DocumentListModel()
    @State private var pendingDelete: Document?
    @State private var deleting = false
    @State private var deleteError: String?
    private var query: String { membership + "|" + search + "|" + (kind ?? "") + "|" + (projectID ?? "") }
    var body: some View {
        Group {
            ForEach(dashboard ? Array(model.rows.prefix(5)) : model.rows) { document in
                if canOpenProjects, let id = document.projectId, !id.isEmpty {
                    HStack(spacing: 12) {
                        EstimateProjectShortcut(id: id, projectLabel: document.linkedProject?.label ?? "")
                        documentLink(document).buttonStyle(.plain)
                    }
                } else if canDelete && document.invoiceNumber == nil && document.issuedInvoiceId == nil {
                    HStack {
                        documentLink(document)
                        Button(role: .destructive) { pendingDelete = document } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete estimate")
                        .disabled(deleting || model.loading)
                    }
                } else {
                    documentLink(document)
                }
            }
            if let deleteError { Text(deleteError).foregroundStyle(.red) }
            if model.loading { ProgressView("Loading documents…") }
            if let error = model.error {
                Text(error).foregroundStyle(.secondary)
                Button("Retry documents") { Task { await load(reset: model.rows.isEmpty) } }
            } else if model.rows.isEmpty && !model.loading { Text("No matching documents.").foregroundStyle(.secondary) }
            if model.more && !dashboard { Button("Load more") { Task { await load(reset: false) } }.disabled(model.loading || deleting) }
            Button("Refresh documents") { Task { await load(reset: true) } }.disabled(model.loading || deleting)
        }
        .task(id: query) { await load(reset: true) }
        .alert("Delete \(pendingDelete?.number ?? "estimate")?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { document in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                deleting = true
                Task { await delete(document) }
            }
        } message: { document in
            let date = document.createdDate.map { String($0.prefix(10)) }
                ?? document.createdAt.map(claimLoggedDate) ?? "N/A"
            Text("Client: \(document.customerName ?? "N/A")\nDate created: \(date)\nPrice: \(amount(document.total))\n\nThis document will remain in Recently Deleted for 30 days before being permanently deleted.")
        }
    }
    private func delete(_ document: Document) async {
        defer { deleting = false }
        deleteError = nil
        deleteSuccess.wrappedValue = nil
        do {
            try await session.business { api, token in
                let current = try await api.document(accessToken: token, membership: membership, id: document.id)
                guard current.invoiceNumber == nil, current.issuedInvoiceId == nil else { throw APIError.conflict }
                _ = try await api.operation("estimates/\(document.id)", token: token, membership: membership, method: "DELETE")
            }
            model.removeDeleted(document.id)
            deleteSuccess.wrappedValue = "\(document.estimateState.replacingOccurrences(of: "-", with: " ").capitalized) \(document.number) deleted successfully!"
        } catch {
            deleteError = (error as? APIError)?.message ?? "Could not delete this estimate. Please try again."
        }
    }
    private func documentLink(_ document: Document) -> some View {
        NavigationLink {
            DocumentDetail(session: session, membership: membership, id: document.id, canWriteEstimates: canWriteEstimates)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(document.number).font(.headline)
                    Spacer()
                    Text(amount(document.total)).font(.headline).monospacedDigit()
                }
                Text(document.customerName ?? "Customer").font(.body)
                Text("\(document.estimateState.capitalized) · \(document.clientState ?? "Not sent")")
                    .font(.subheadline).foregroundStyle(WorkspaceDesign.primary)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(WorkspaceDesign.orange.opacity(0.1)).clipShape(Capsule())
            }
            .contentShape(Rectangle())
        }
    }
    private func load(reset: Bool) async { await model.load(session, membership: membership, search: search, kind: kind, reset: reset, dashboard: dashboard, projectID: projectID) }
}

private struct ProjectWorkOrdersSection: View {
    let session: Session
    let membership: String
    let projectID: String
    @State private var rows: [OperationRow]?
    @State private var loadError: String?

    var body: some View {
        Section("Work Orders") {
            if let loadError {
                Text(loadError).foregroundStyle(.red)
                Button("Retry") { Task { await load() } }
            } else if let rows {
                if rows.isEmpty { Text("No linked work orders.").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    NavigationLink {
                        OperationalDetail(session: session, membership: membership, module: .workOrders, id: row.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.text("woNumber"))
                            Text([row.text("customerName"), row.text("status")].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                ProgressView("Loading work orders…")
            }
        }
        .task(id: projectID) { await load() }
    }

    private func load() async {
        loadError = nil
        var url = URLComponents()
        url.path = "work-orders"
        url.queryItems = [URLQueryItem(name: "projectId", value: projectID)]
        guard let path = url.string else { return }
        do {
            let orders = try await session.business { api, token in
                try APIClient.operationRows(await api.operation(path, token: token, membership: membership))
            }
            if !Task.isCancelled { rows = orders }
        } catch {
            if !Task.isCancelled { loadError = (error as? APIError)?.message ?? "Could not load work orders." }
        }
    }
}

private struct ProjectInventoryPurchasing: View {
    enum SectionTab: String, CaseIterable {
        case inventory = "Inventory"
        case purchasing = "Purchasing"
        case shipping = "Shipping & Receiving"
    }

    let session: Session
    let membership: String
    let projectID: String
    let archived: Bool
    @State var tab: SectionTab = .inventory
    @State private var search = ""
    @State private var page = 1
    @State private var revision = 0
    @State private var orderFilter: String?
    @State private var rows: [OperationRow]?
    @State private var more = false
    @State private var canAssign = false
    @State private var canImport = false
    @State private var canOrder = false
    @State private var canManage = false
    @State private var canChangeStatus = false
    @State private var error: String?
    @State private var editor: ProjectInventoryEditor.Entry?

    @State private var addingItems = false
    @State private var importingCollection = false
    @State private var showCatalog = false
    @State private var draftID: String?
    @State private var orderBusy = false
    @State private var orderError: String?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var pendingRequests: [String: String] = [:]

    private var projectPath: String { "projects/\(projectID)" }
    private var requestPath: String {
        var url = URLComponents()
        if tab == .inventory {
            url.path = "\(projectPath)/inventory"
            url.queryItems = [.init(name: "search", value: search), .init(name: "page", value: String(page)), .init(name: "assignedOnly", value: showCatalog ? "false" : "true"), .init(name: "grouped", value: "true")]
        } else {
            url.path = "purchase-orders"
            url.queryItems = [.init(name: "projectId", value: projectID), .init(name: "limit", value: "25"),
                              .init(name: "offset", value: String((page - 1) * 25))]
            if let orderFilter { url.queryItems?.append(.init(name: "orderId", value: orderFilter)) }
        }
        return url.string ?? url.path
    }

    var body: some View {
        List {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(SectionTab.allCases, id: \.self) { section in
                        Button(section.rawValue) { changeTab(section) }
                            .buttonStyle(.bordered)
                            .tint(tab == section ? WorkspaceDesign.primary : .secondary)
                            .accessibilityAddTraits(tab == section ? .isSelected : [])
                    }
                }
            }
            if tab == .inventory {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(showCatalog ? "Inventory catalog" : "Inventory").font(.headline)
                        Spacer()
                        inventoryActions
                    }
                    VStack(alignment: .trailing) {
                        Text(showCatalog ? "Inventory catalog" : "Inventory").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                        inventoryActions
                    }
                }
                if canOrder {
                    Button(showCatalog ? "Show project inventory" : "Browse inventory for purchasing") {
                        showCatalog.toggle()
                        search = ""
                        page = 1
                    }
                }
                TextField("Search name or SKU", text: $search)
                    .onChange(of: search) { _, _ in page = 1 }
            } else {
                if orderFilter != nil {
                    Button("Show all purchase orders") { draftID = nil; changeTab(tab) }
                }
            }
            if let orderError { Text(orderError).foregroundStyle(.red) }
            if let error {
                Text(error).foregroundStyle(.red)
                Button("Retry") { revision += 1 }
            } else if let rows {
                if rows.isEmpty {
                    Text(tab == .inventory
                         ? (search.isEmpty && !showCatalog ? #"There are no items in this project's inventory, select "Add Items" or "Import Collection" to add some."# : "No matching project inventory items.")
                         : "No linked purchase orders.")
                }
                if tab == .inventory {
                    inventoryTable(rows)
                } else {
                    ForEach(rows) { purchaseRow($0) }
                }
                if page > 1 || more {
                    HStack {
                        Button("Previous") { page -= 1 }.disabled(page == 1)
                        Spacer()
                        Text("Page \(page)")
                        Spacer()
                        Button("Next") { page += 1 }.disabled(!more)
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                ProgressView()
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.footnote.weight(.semibold))
                    .padding(12).foregroundStyle(.white)
                    .background(.black.opacity(0.85), in: Capsule())
                    .padding().allowsHitTesting(false)
            }
        }
        .onDisappear { toastTask?.cancel(); toast = nil }
        .workspaceSurface()
        .navigationTitle(tab == .shipping ? tab.rawValue : "Inventory & Purchasing")
        .task(id: "\(requestPath):\(revision)") { await load() }
        .onAppear { revision += 1 }
        .refreshable { await load() }
        .sheet(isPresented: $addingItems) {
            ProjectInventoryPicker(session: session, membership: membership, path: "\(projectPath)/inventory") { lines in
                try await addInventory(lines)
                addingItems = false
            }
        }
        .sheet(isPresented: $importingCollection) {
            NativeCollectionImportPicker(session: session, membership: membership, productsOnly: true) { lines in
                try await addInventory(lines)
                importingCollection = false
            }
        }
        .sheet(item: $editor) { entry in
            ProjectInventoryEditor(session: session, membership: membership, projectPath: projectPath, entry: entry) {
                if entry.mode == .assign { page = 1 }
                revision += 1
            }
        }
    }

    @ViewBuilder private var inventoryActions: some View {
        if !showCatalog && canAssign && rows != nil {
            HStack {
                Button("Add Items") { addingItems = true }
                if canImport { Button("Import Collection") { importingCollection = true } }
            }
            .buttonStyle(.bordered)
        }
    }

    private func addInventory(_ lines: [[String: Any]]) async throws {
        var quantities: [Int: Double] = [:]
        for line in lines {
            guard let id = line["productId"] as? Int, let quantity = line["quantity"] as? Double else {
                throw APIError.invalidResponse
            }
            quantities[id, default: 0] += quantity
        }
        let products = quantities.keys.sorted()
        let items = products.map { ["productId": $0, "quantity": (quantities[$0, default: 0] * 100).rounded() / 100] as [String: Any] }
        let key = products.map { "\($0):\(quantities[$0, default: 0])" }.joined(separator: ",")
        let requestID = pendingRequests[key] ?? UUID().uuidString
        pendingRequests[key] = requestID
        _ = try await session.business { api, token in
            try await api.operation("\(projectPath)/inventory/assignments", token: token, membership: membership,
                                    method: "POST", body: ["requestId": requestID, "items": items])
        }
        pendingRequests[key] = nil
        showCatalog = false
        search = ""
        page = 1
        revision += 1
    }

    private func changeTab(_ section: SectionTab, orderID: String? = nil) {
        tab = section
        orderFilter = orderID
        page = 1
    }

    private func load() async {
        let path = requestPath
        rows = nil
        error = nil
        do {
            let data = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership)
            }
            guard !Task.isCancelled, requestPath == path else { return }
            let object = data as? [String: Any]
            let items = try APIClient.operationRows(data)
            canAssign = !archived && (object?["canAssign"] as? Bool == true)
            canImport = object?["canImport"] as? Bool == true
            if tab == .inventory { canOrder = !archived && (object?["canOrder"] as? Bool == true) }
            canManage = !archived && (object?["canManage"] as? Bool == true)
            canChangeStatus = !archived && (object?["canChangeStatus"] as? Bool == true)
            let total = (object?["pagination"] as? [String: Any])?["total"] as? Int ?? 0
            more = tab == .inventory ? (object?["hasMore"] as? Bool == true) : page * 25 < total
            rows = items
        } catch {
            if !Task.isCancelled, requestPath == path { self.error = (error as? APIError)?.message ?? "Could not load project records." }
        }
    }

    private func inventoryTable(_ items: [OperationRow]) -> some View {
        let groups: [(String, String, Color)] = [
            ("product", "Products", .orange), ("labor", "Labor", .blue),
            ("tool", "Tools", .green), ("equipment", "Equipment", .purple),
            ("estimate-only", "Other estimate items", .gray)
        ]
        return ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Title")
                    Text("Price")
                    Text("Available")
                    Text("Assigned")
                    Color.clear.frame(width: 44, height: 1)
                }
                .font(.caption.weight(.semibold))
                ForEach(groups.indices.filter { groups[$0].0 != "estimate-only" || items.contains { $0.text("itemType") == "estimate-only" } }, id: \.self) { index in
                    let (type, title, color) = groups[index]
                    Text(title).font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8).background(color.opacity(0.12))
                        .gridCellColumns(5)
                    ForEach(items.filter { $0.text("itemType") == type }) { row in
                        inventoryRow(row)
                        Divider().gridCellColumns(5)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderless)
    }

    private func inventoryRow(_ row: OperationRow) -> some View {
        let orders = (row.value["orders"] as? [[String: Any]] ?? []).map { OperationRow(value: $0) }
        return GridRow {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                if let quantity = Double(row.text("estimatedQuantity")) {
                    Text("Estimated: \(quantity.formatted())").foregroundStyle(.secondary)
                }
                ForEach(orders) { order in
                    Button(order.title) { changeTab(.purchasing, orderID: order.id) }
                }
            }.frame(width: 112, alignment: .leading)
            Text(Double(row.text("price"))?.formatted(.currency(code: "USD")) ?? "—")
            Text(value(row, "available"))
            if row.text("itemType") == "product", canAssign,
               (Double(row.text("available")) ?? 0) > 0 || (Double(row.text("assignedQuantity")) ?? 0) > 0 {
                Button(row.text("assignedQuantity")) { editor = .init(row: row, mode: .assign) }
                    .accessibilityLabel("Edit assignment for \(row.title), \(row.text("assignedQuantity")) assigned")
            } else {
                Text(value(row, "assignedQuantity"))
            }
            if canOrder && ["product", "tool", "equipment"].contains(row.text("itemType")) {
                Button { Task { await addToOrder(row) } } label: {
                    Image(systemName: "truck.box").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Add \(row.title) to purchase order")
                .disabled(orderBusy)
            } else {
                Color.clear.frame(width: 44, height: 1)
            }
        }.font(.caption)
    }

    @MainActor private func addToOrder(_ row: OperationRow) async {
        guard !orderBusy, let id = Int(row.id) else { return }
        orderBusy = true
        orderError = nil
        defer { orderBusy = false }
        let key = "order:\(draftID ?? ""):\(row.text("itemType")):\(id)"
        let requestID = pendingRequests[key] ?? UUID().uuidString
        pendingRequests[key] = requestID
        var body: [String: Any] = [
            "requestId": requestID, "productId": id, "itemType": row.text("itemType"),
            "quantity": 1, "vendor": "", "expectedDeliveryDate": NSNull()
        ]
        if let draftID { body["orderId"] = draftID }
        let payload = body
        do {
            let result = try await session.business { api, token in
                try await api.operation("\(projectPath)/inventory/orders", token: token, membership: membership,
                                        method: "POST", body: payload)
            }
            guard let id = (result as? [String: Any])?["id"] as? String else { throw APIError.invalidResponse }
            pendingRequests[key] = nil
            draftID = id
            changeTab(.purchasing, orderID: id)
            revision += 1
            toastTask?.cancel()
            toast = "\(row.title) added to purchase order"
            toastTask = Task {
                try? await Task.sleep(for: .milliseconds(1500))
                if !Task.isCancelled { toast = nil }
            }
        } catch {
            orderError = (error as? APIError)?.message ?? "The item could not be added."
        }
    }

    private func purchaseRow(_ row: OperationRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if tab == .shipping {
                ProjectShippingStatusRow(order: row)
            } else {
                Text(row.title).font(.headline)
                Text(row.text("status").replacingOccurrences(of: "_", with: " ").capitalized)
            }
            LabeledContent("Supplier", value: value(row, "vendor"))
            LabeledContent("Cost", value: Double(row.text("total"))?.formatted(.currency(code: "USD")) ?? "—")
            LabeledContent("Order date", value: value(row, "orderedAt", date: true))
            LabeledContent("Ordered by", value: value(row, "orderedByName"))
            LabeledContent("Expected delivery", value: value(row, "expectedDeliveryDate", date: true))
            if tab == .shipping {
                ForEach(ProjectInventoryEditor.shipmentFields, id: \.key) { field in
                    LabeledContent(field.label, value: value(row, field.key))
                }
                let receivers = (row.value["receivedByNames"] as? [String] ?? []).joined(separator: ", ")
                LabeledContent("Received by", value: receivers.isEmpty ? "—" : receivers)
                LabeledContent("Received on", value: value(row, "receivedAt", date: true))
                if canManage { Button("Edit shipping details") { editor = .init(row: row, mode: .shipment) } }
                Button("View in Purchasing") { changeTab(.purchasing, orderID: row.id) }
            } else {
                if orderFilter != nil {
                    ForEach((row.value["lineItems"] as? [[String: Any]] ?? []).map { OperationRow(value: $0) }) { line in
                        Text("\(line.text("nameSnapshot")) × \(line.text("quantity"))")
                    }
                }
                NavigationLink("Manage purchase order") {
                    OperationalDetail(session: session, membership: membership, module: .purchasing, id: row.id,
                                      readOnlyPurchase: !canChangeStatus)
                }
                Button("Shipping & Receiving") { changeTab(.shipping, orderID: row.id) }
            }
        }
        .buttonStyle(.borderless)
    }

    private func value(_ row: OperationRow, _ key: String, date: Bool = false) -> String {
        let value = row.text(key)
        return value.isEmpty ? "—" : date ? String(value.prefix(10)) : value
    }
}

private struct ProjectShippingStatusRow: View {
    let order: OperationRow
    @State private var showsStatus = false

    private var status: String {
        switch order.text("status") {
        case "draft": return "Not ordered"
        case "shipped": return "Shipped"
        case "received": return "Delivered"
        case "cancelled": return "Cancelled"
        default: return "Ordered"
        }
    }

    var body: some View {
        Button { showsStatus = true } label: {
            HStack {
                Text(order.title).font(.headline)
                Spacer()
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .alert("Status", isPresented: $showsStatus) {
            Button("Close", role: .cancel) {}
        } message: {
            Text(status)
        }
    }
}

private struct ProjectInventoryEditor: View {
    enum Mode { case assign, order, shipment }
    struct Entry: Identifiable {
        let row: OperationRow
        let mode: Mode
        var id: String { row.id }
    }

    static let shipmentFields = [
        (key: "shippingContact", label: "Shipping contact"), (key: "shipFrom", label: "Ship from"),
        (key: "receivingContact", label: "Receiving contact"), (key: "shipTo", label: "Ship to"),
    ]
    let session: Session
    let membership: String
    let projectPath: String
    let entry: Entry
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var quantity = ""
    @State private var supplier = ""
    @State private var deliveryDate = ""
    @State private var shipping: [String: String] = [:]
    @State private var requestID = UUID()
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Text(entry.row.title).font(.headline)
                if entry.mode != .shipment {
                    TextField("Quantity", text: $quantity).keyboardType(.decimalPad)
                }
                if entry.mode == .order { TextField("Supplier", text: $supplier) }
                if entry.mode == .shipment {
                    ForEach(Self.shipmentFields, id: \.key) { field in
                        TextField(field.label, text: Binding(get: { shipping[field.key, default: ""] },
                                                            set: { shipping[field.key] = $0 }))
                    }
                }
                if entry.mode != .assign {
                    TextField("Expected delivery (YYYY-MM-DD)", text: $deliveryDate).keyboardType(.numbersAndPunctuation)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(entry.mode == .order ? "Create draft" : "Save") { Task { await save() } }
            }
            .disabled(busy)
            .navigationTitle(entry.mode == .assign ? "Project assignment" : entry.mode == .order ? "New purchase order" : "Shipment details")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
        }
        .onAppear {
            quantity = entry.mode == .assign ? entry.row.text("assignedQuantity") : "1"
            deliveryDate = String(entry.row.text("expectedDeliveryDate").prefix(10))
            shipping = Dictionary(uniqueKeysWithValues: Self.shipmentFields.map { ($0.key, entry.row.text($0.key)) })
        }
    }

    private func save() async {
        let row = entry.row
        let date: Any = deliveryDate.isEmpty ? NSNull() : deliveryDate
        let path: String
        let method: String
        let body: [String: Any]
        switch entry.mode {
        case .assign, .order:
            guard let amount = Decimal(string: quantity, locale: .current), !amount.isNaN,
                  amount >= (entry.mode == .assign ? 0 : 0.01), let productID = Int(row.id) else {
                error = "Enter a valid quantity."
                return
            }
            let number = NSDecimalNumber(decimal: amount)
            if entry.mode == .assign {
                path = "\(projectPath)/inventory/\(productID)"
                method = "PUT"
                body = ["quantity": number, "previousQuantity": row.value["assignedQuantity"] ?? 0]
            } else {
                path = "\(projectPath)/inventory/orders"
                method = "POST"
                body = ["quantity": number, "productId": productID, "vendor": supplier,
                        "expectedDeliveryDate": date, "requestId": requestID.uuidString.lowercased()]
            }
        case .shipment:
            path = "\(projectPath)/shipments/\(row.id)"
            method = "PATCH"
            var fields: [String: Any] = shipping
            fields["version"] = row.value["version"]
            fields["expectedDeliveryDate"] = date
            body = fields
        }
        busy = true
        error = nil
        defer { busy = false }
        do {
            _ = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership, method: method, body: body)
            }
            onSaved()
            dismiss()
        } catch {
            self.error = (error as? APIError)?.message ?? "Save could not be confirmed. Check the details and retry."
        }
    }
}

private struct ProjectTeam: View {
    let session: Session
    let membership: String
    let projectID: String
    let canAdd: Bool
    @State private var members: [OperationRow]?
    @State private var workOrdersVisible = false
    @State private var adding = false
    @State private var busy = false
    @State private var contact = ""
    @State private var error: String?

    private var path: String { "projects/\(projectID)/team" }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if let members {
                if members.isEmpty { Text("This project has no team members yet.") }
                if canAdd {
                    if adding {
                        TextField("Employee email or phone number", text: $contact)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(busy)
                        Button("Add member") { Task { await add() } }
                            .disabled(busy || contact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Cancel") { adding = false; error = nil }.disabled(busy)
                    } else {
                        Button(members.isEmpty ? "Add members to the team!" : "Add team member") { adding = true }
                    }
                }
                if !workOrdersVisible { Text("Work order details require work order access.") }
                ForEach(members) { member in
                    DisclosureGroup(member.text("name")) {
                        let assignments = rows(member, "assignments")
                        if workOrdersVisible && assignments.isEmpty { Text("No linked work order assignments.") }
                        ForEach(assignments) { assignment in
                            NavigationLink("Work order \(assignment.text("workOrderNumber"))") {
                                OperationalDetail(session: session, membership: membership, module: .workOrders,
                                                  id: assignment.text("workOrderId"))
                            }
                            Text("Assigned tasks").font(.headline)
                            let tasks = rows(assignment, "tasks")
                            if tasks.isEmpty { Text("No tasks assigned.") }
                            ForEach(tasks) { task in
                                Text(task.text("name") + (task.value["completed"] as? Bool == true ? " (completed)" : ""))
                            }
                            Text("Recent workdays").font(.headline)
                            let days = rows(assignment, "days")
                            if days.isEmpty { Text("No workdays recorded.") }
                            ForEach(days) { day in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(day.text("localDate")).fontWeight(.semibold)
                                    Text("\(time(day, "clockInAt")) to \(time(day, "clockOutAt")) · Worked \(duration(day, "netWorkedMs"))")
                                    Text("Break \(duration(day, "breakDurationMs")) · Lunch \(duration(day, "lunchDurationMs"))")
                                    if let location = day.value["location"] as? [String: Double],
                                       let latitude = location["latitude"], let longitude = location["longitude"] {
                                        Text(String(format: "Clock-in GPS %.5f, %.5f", latitude, longitude))
                                    } else {
                                        Text("Clock-in GPS unavailable")
                                    }
                                }
                                .font(.subheadline)
                            }
                        }
                    }
                }
            } else if error != nil {
                Button("Retry") { Task { await load() } }
            } else {
                ProgressView("Loading team…")
            }
        }
        .navigationTitle("Team")
        .task(id: path) { await load() }
        .refreshable { await load() }
    }

    private func rows(_ row: OperationRow, _ key: String) -> [OperationRow] {
        (row.value[key] as? [[String: Any]] ?? []).map { OperationRow(value: $0) }
    }

    private func duration(_ day: OperationRow, _ key: String) -> String {
        let minutes = (day.value[key] as? NSNumber)?.intValue ?? 0
        return "\(minutes / 3_600_000)h \(minutes / 60_000 % 60)m"
    }

    private func time(_ day: OperationRow, _ key: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: day.text(key)) else { return "in progress" }
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: day.text("timezone"))
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func load() async {
        error = nil
        do {
            let result = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership)
            }
            let team = OperationRow(value: result as? [String: Any] ?? [:])
            members = rows(team, "members")
            workOrdersVisible = team.value["workOrdersVisible"] as? Bool == true
        } catch { self.error = error.localizedDescription }
    }

    private func add() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership, method: "POST", body: ["contact": contact])
            }
            contact = ""
            adding = false
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

private struct ProjectFinancials: View {
    struct Money: Decodable {
        let amount: Double
        let currency: String
    }

    struct Category: Decodable {
        let category: String
        let amount: Double
        let currency: String
    }

    struct Receipt: Decodable, Identifiable {
        let id, date, name, category, orderNumber, currency: String
        let amount: Double
    }

    struct Workday: Decodable {
        let date: String
        let hours: Double
        let amount: Double?
        let unpriced: Int
    }

    struct Report: Decodable {
        let available: Bool
        let estimatedMaterials: Double?
        let unpricedEstimateLines, unpricedReceipts: Int
        let documentedTotals: [Money]
        let costs: [Category]
        let receipts: [Receipt]
        let dailyLabor: [Workday]
    }

    let session: Session
    let membership: String
    let projectID: String
    @State private var report: Report?
    @State private var failed = false

    private func money(_ amount: Double, currency: String = "USD") -> String {
        amount.formatted(.currency(code: currency))
    }

    var body: some View {
        List {
            if let report {
                if !report.available {
                    Text("The linked estimates have no usable cost values.")
                } else if report.estimatedMaterials == nil && report.documentedTotals.isEmpty {
                    Text("No priced receipts or labor costs have been recorded for this project.")
                }
                if report.estimatedMaterials != nil || !report.documentedTotals.isEmpty {
                    Section("Cost summary") {
                        if let materials = report.estimatedMaterials {
                            LabeledContent("Estimated materials", value: money(materials))
                            Text("Linked estimate quantities at current catalog cost").font(.caption)
                        }
                        ForEach(report.documentedTotals, id: \.currency) { total in
                            LabeledContent("Known cost · \(total.currency)", value: money(total.amount, currency: total.currency))
                        }
                    }
                }
                if report.unpricedEstimateLines > 0 {
                    Text("\(report.unpricedEstimateLines) linked estimate line(s) have no usable estimated cost.").font(.caption)
                }
                if !report.costs.isEmpty {
                    Section("Documented cost by category") {
                        ForEach(report.documentedTotals, id: \.currency) { total in
                            let costs = report.costs.filter { $0.currency == total.currency }
                            let maximum = max(1, costs.map(\.amount).max() ?? 0)
                            ForEach(costs, id: \.category) { cost in
                                VStack(alignment: .leading, spacing: 6) {
                                    LabeledContent(cost.category, value: money(cost.amount, currency: cost.currency))
                                    ProgressView(value: cost.amount, total: maximum)
                                        .tint(WorkspaceDesign.primary).accessibilityHidden(true)
                                }
                            }
                        }
                    }
                }
                if !report.dailyLabor.isEmpty {
                    Section("Daily labor cost") {
                        Text("Closed workdays at the current hourly rate from linked estimate labor items.").font(.caption)
                        ForEach(report.dailyLabor, id: \.date) { day in
                            let hours = day.hours.formatted(.number.precision(.fractionLength(2)))
                            LabeledContent("\(day.date) · \(hours) hr", value: day.amount.map { money($0) } ?? "Cost unavailable")
                            if day.unpriced > 0 {
                                Text("\(day.unpriced) workday(s) without a clear rate").font(.caption)
                            }
                        }
                    }
                }
                if !report.receipts.isEmpty || report.unpricedReceipts > 0 {
                    Section("Purchase receipt timeline") {
                        if report.unpricedReceipts > 0 {
                            Text("\(report.unpricedReceipts) receipt(s) have no recorded price.").font(.caption)
                        }
                        ForEach(report.receipts) { receipt in
                            LabeledContent {
                                Text(money(receipt.amount, currency: receipt.currency))
                            } label: {
                                Text(receipt.name)
                                Text("\(receipt.date.prefix(10)) · \(receipt.orderNumber) · \(receipt.category)").font(.caption)
                            }
                        }
                    }
                }
            } else if failed {
                Text("Could not load project financials. Check your access or try again.")
                Button("Retry") { Task { await load() } }
            } else {
                ProgressView("Loading financials")
            }
        }
        .navigationTitle("Financials")
        .task(id: projectID) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        failed = false
        do {
            let response = try await session.business { api, token in
                try await api.operation("projects/\(projectID)/financials", token: token, membership: membership)
            }
            report = try JSONDecoder().decode(Report.self, from: JSONSerialization.data(withJSONObject: response))
        } catch is CancellationError {
            return
        } catch {
            report = nil
            failed = true
        }
    }
}

private struct ProjectInspections: View {
    let session: Session
    let membership: String
    let projectID: String
    let canAdd: Bool
    @State private var rows: [OperationRow]?
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var editing = false
    @State private var saving = false
    @State private var requestID = UUID()
    @State private var location = ""
    @State private var inspectionNumber = ""
    @State private var inspectionReason = ""
    @State private var status = ""
    @State private var failureReason = ""
    @State private var inspectorName = ""
    @State private var previous = false
    @State private var notes = ""
    @State private var punchListID: String?
    @State private var showingPunchList = false
    @State private var date = Date.now
    @State private var requiredItems = ""
    @State private var editingInspectionID: String?

    private var path: String { "projects/\(projectID)/inspections" }
    private var trimmedLocation: String { location.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            if canAdd, rows != nil, !editing {
                Button {
                    requestID = UUID()
                    location = ""
                    inspectorName = ""
                    inspectionNumber = String((rows?.count ?? 0) + 1)
                    inspectionReason = ""
                    status = ""
                    failureReason = ""
                    previous = false
                    notes = ""
                    date = .now
                    requiredItems = ""
                    editingInspectionID = nil
                    saveError = nil
                    editing = true
                } label: {
                    Label("Add Inspection", systemImage: "plus")
                }
                .disabled(saving)
                if let saveError { Text(saveError).foregroundStyle(.red) }
            }
            if canAdd && editing && editingInspectionID == nil {
                Section {
                    VStack(spacing: 8) {
                        ForEach([true, false], id: \.self) { isPrevious in
                            Button {
                                previous = isPrevious
                            } label: {
                                Text(inspectionLabel(previous: isPrevious))
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(previous == isPrevious ? Color.white : Color.accentColor)
                                    .background(previous == isPrevious ? Color.accentColor : Color.accentColor.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityAddTraits(previous == isPrevious ? .isSelected : [])
                        }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    requiredItemsEditor
                }
                .disabled(saving)
            }
            if let rows {
                if rows.isEmpty { Text("No inspections yet.").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.text("inspectionName").isEmpty ? "Inspection \(row.text("inspectionNumber"))" : row.text("inspectionName")).font(.headline)
                        let outcome = row.text("status")
                        Text(statusLabel(outcome))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(outcome == "needs_work" ? Color.black : Color.primary)
                            .background(statusColor(outcome), in: Capsule())
                        if !row.text("inspectionReason").isEmpty { Text(row.text("inspectionReason")) }
                        if outcome == "failed" { Text("Failure Reason: \(row.text("failureReason"))") }
                        if !row.text("inspectorName").isEmpty { Text(row.text("inspectorName")) }
                        Text(row.text("scheduledDate")).font(.subheadline).foregroundStyle(.secondary)
                        if !row.text("location").isEmpty { Text(row.text("location")) }
                        let items = row.text("requiredItems")
                        let savedNotes = row.text("notes")
                        if canAdd && editing && editingInspectionID == row.id {
                            requiredItemsEditor
                                .disabled(saving)
                        } else {
                            if !savedNotes.isEmpty {
                                Text("Note").font(.subheadline.bold())
                                Text(savedNotes)
                            }
                            if !items.isEmpty {
                                Text("Required Items").font(.subheadline.bold())
                                Text(items)
                            }
                            if canAdd && !editing {
                                Button("Edit Inspection") {
                                    editingInspectionID = row.id
                                    inspectionNumber = row.text("inspectionNumber")
                                    inspectorName = row.text("inspectorName")
                                    inspectionReason = row.text("inspectionReason")
                                    location = row.text("location")
                                    status = row.text("status")
                                    failureReason = row.text("failureReason")
                                    requiredItems = items
                                    notes = savedNotes
                                    saveError = nil
                                    editing = true
                                }
                                .buttonStyle(.borderless)
                                .disabled(saving)
                            }
                        }
                    }
                    NavigationLink("Update Notes") {
                        ProjectUpdateNotes(session: session, membership: membership,
                                           path: "\(path)/\(row.id)/notes", title: "Update Notes", canAdd: canAdd)
                    }
                    .disabled(editing || saving)
                    let hasPunchList = row.value["hasPunchList"] as? Bool == true
                    if hasPunchList || canAdd {
                        Button(hasPunchList ? "Open Punch List" : "Create punchlist") {
                            Task { await openPunchList(row, exists: hasPunchList) }
                        }
                        .disabled(editing || saving)
                    }
                }
            } else if let loadError {
                Text(loadError).foregroundStyle(.red)
                Button("Retry") { Task { await load() } }
            } else {
                ProgressView("Loading inspections…")
            }
            ProjectWorkOrdersSection(session: session, membership: membership, projectID: projectID)
        }
        .workspaceSurface()
        .navigationTitle("Inspections")
        .navigationDestination(isPresented: $showingPunchList) {
            if let punchListID {
                ProjectUpdateNotes(session: session, membership: membership,
                                   path: "\(path)/\(punchListID)/punch-list/notes",
                                   title: "Inspection Punch List", canAdd: canAdd, punchList: true, inspectionPunchList: true)
            }
        }
        .task { await load() }
    }

    private func inspectionLabel(previous: Bool) -> String {
        previous ? "Previous Inspection" : "Upcoming Inspection"
    }

    private func dateString(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: value)
    }

    private func openPunchList(_ row: OperationRow, exists: Bool) async {
        guard !editing, !saving else { return }
        if !exists {
            guard canAdd else { return }
            saving = true
            saveError = nil
            defer { saving = false }
            let endpoint = "\(path)/\(row.id)/punch-list"
            do {
                _ = try await session.business { api, token in
                    try await api.operation(endpoint, token: token, membership: membership, method: "POST", body: [:])
                }
                var value = row.value
                value["hasPunchList"] = true
                rows = rows?.map { $0.id == row.id ? OperationRow(value: value) : $0 }
            } catch is CancellationError {
                return
            } catch {
                saveError = (error as? APIError)?.message ?? "Could not create the punch list."
                return
            }
        }
        punchListID = row.id
        showingPunchList = true
    }

    private func statusLabel(_ value: String) -> String {
        switch value {
        case "passed": "Passed"
        case "needs_work": "Need Work"
        case "failed": "Failed"
        default: "Pending"
        }
    }

    private func statusColor(_ value: String) -> Color {
        switch value {
        case "passed": .green.opacity(0.25)
        case "needs_work": .yellow
        case "failed": .red.opacity(0.25)
        default: .gray.opacity(0.2)
        }
    }

    private var validDraft: Bool {
        let names = [inspectorName, location]
        return names.allSatisfy { (1...250).contains($0.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count) } &&
            [requiredItems, notes, inspectionReason, failureReason].allSatisfy { $0.utf16.count <= 4000 } &&
            (status != "failed" || !failureReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var requiredItemsEditor: some View {
        Group {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Inspection Number").font(.caption)
                    Text("Inspection \(inspectionNumber)")
                }
                .accessibilityElement(children: .combine)
                TextField("Inspector Name", text: $inspectorName)
            }
            TextField("Reason for inspection", text: $inspectionReason, axis: .vertical)
            TextField("Location", text: $location)
            TextField("Required Items", text: $requiredItems, axis: .vertical)
                .lineLimit(3...8)
            TextField("Note", text: $notes, axis: .vertical)
                .lineLimit(3...8)
            Picker("Status", selection: $status) {
                ForEach(["", "passed", "needs_work", "failed"], id: \.self) { value in
                    Text(statusLabel(value)).tag(value)
                }
            }
            .listRowBackground(statusColor(status))
            if status == "failed" {
                TextField("Failure Reason", text: $failureReason, axis: .vertical)
            }
            if let saveError { Text(saveError).foregroundStyle(.red) }
            Button(saving ? "Saving…" : "Save Inspection") {
                Task { await save() }
            }
            .buttonStyle(.borderless)
            .disabled(!validDraft)
            Button("Cancel", role: .cancel) { editing = false }
                .buttonStyle(.borderless)
        }
    }

    private func load() async {
        loadError = nil
        do {
            let result = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership)
            }
            rows = try APIClient.operationRows(result)
        } catch is CancellationError {
            return
        } catch {
            loadError = (error as? APIError)?.message ?? "Could not load inspections."
        }
    }

    private func save() async {
        guard canAdd, editing, !saving, validDraft else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        let editingID = editingInspectionID
        let endpoint = editingID.map { "\(path)/\($0)" } ?? path
        var details = ["inspectorName": inspectorName,
                       "inspectionReason": inspectionReason, "location": trimmedLocation, "notes": notes,
                       "requiredItems": requiredItems, "status": status, "failureReason": failureReason]
        if editingID == nil {
            details["id"] = requestID.uuidString
            details["scheduledDate"] = dateString(date)
            details["inspectionType"] = previous ? "previous" : "upcoming"
        }
        let body = details
        do {
            let result = try await session.business { api, token in
                try await api.operation(endpoint, token: token, membership: membership, method: editingID == nil ? "POST" : "PATCH", body: body)
            }
            guard let value = result as? [String: Any] else { throw APIError.invalidResponse }
            let inspection = OperationRow(value: value)
            rows = ((rows ?? []).filter { $0.id != inspection.id } + [inspection]).sorted {
                ($0.text("scheduledDate"), $0.id) < ($1.text("scheduledDate"), $1.id)
            }
            editing = false
        } catch is CancellationError {
            return
        } catch {
            saveError = (error as? APIError)?.message ?? "Could not save the inspection."
        }
    }
}

private struct ProjectUpdateNotes: View {
    let session: Session
    let membership: String
    let path: String
    let title: String
    let canAdd: Bool
    var punchList = false
    var projectID: String? = nil
    var inspectionPunchList = false
    @State private var addingItem = false
    @State private var statusError: String?
    @State private var rows: [OperationRow]?
    @State private var requestID: UUID?
    @State private var note = ""
    @State private var selectedItemNumbers: Set<Int> = []
    @State private var itemName = ""
    @State private var itemLocation = ""
    @State private var saving = false
    @State private var loadError: String?
    @State private var saveError: String?

    private func itemTitle(_ row: OperationRow) -> String {
        let name = row.text("name")
        let prefix = (row.value["itemNumber"] as? Int).map { String(format: "%03d - ", $0) } ?? ""
        return prefix + (name.isEmpty ? row.text("text") : name)
    }

    private var validNote: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && note.utf16.count <= 4000 &&
            (!addingItem || [itemName, itemLocation].allSatisfy {
                (1...250).contains($0.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count)
            })
    }

    var body: some View {
        List {
            if let rows {
                if punchList {
                    let items = rows.compactMap { $0.value["completed"] as? Bool }
                    Text(items.isEmpty ? "No punch-list items yet." : "\(items.filter { !$0 }.count) of \(items.count) items open")
                        .foregroundStyle(.secondary)
                    if let statusError { Text(statusError).foregroundStyle(.red) }
                }
                if canAdd {
                    Section {
                        if requestID != nil {
                            if addingItem {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Image(systemName: "square").accessibilityHidden(true)
                                        TextField("Name", text: $itemName)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                    HStack(alignment: .firstTextBaseline) {
                                        Text("Location:").bold().accessibilityHidden(true)
                                        TextField("Location", text: $itemLocation, prompt: Text(""))
                                            .textFieldStyle(.roundedBorder)
                                    }
                                    HStack(alignment: .firstTextBaseline) {
                                        Text("Reason:").bold().accessibilityHidden(true)
                                        TextField("Reason", text: $note, prompt: Text(""), axis: .vertical)
                                            .lineLimit(3...8)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                }
                            } else {
                                TextField("Update note", text: $note, axis: .vertical)
                                    .lineLimit(3...8)
                                if punchList && !inspectionPunchList {
                                    let items = rows.compactMap { row in
                                        (row.value["itemNumber"] as? Int).map { (number: $0, row: row) }
                                    }.sorted { $0.number < $1.number }
                                    if !items.isEmpty {
                                        DisclosureGroup(selectedItemNumbers.isEmpty ? "Punch-list items" :
                                            "Punch-list items (\(selectedItemNumbers.count) selected)") {
                                            ForEach(items, id: \.number) { item in
                                                Toggle(isOn: Binding(
                                                    get: { selectedItemNumbers.contains(item.number) },
                                                    set: { selected in
                                                        if selected { selectedItemNumbers.insert(item.number) }
                                                        else { selectedItemNumbers.remove(item.number) }
                                                    }
                                                )) {
                                                    Label(itemTitle(item.row), systemImage: selectedItemNumbers.contains(item.number)
                                                        ? "checkmark.square.fill" : "square")
                                                }.toggleStyle(.button)
                                            }
                                        }
                                    }
                                }
                            }
                            if let saveError { Text(saveError).foregroundStyle(.red) }
                            Button(saving ? "Saving…" : (addingItem ? "Save Item" : "Save Note")) { Task { await save() } }
                                .disabled(!validNote)
                            Button("Cancel", role: .cancel) { requestID = nil }
                        } else {
                            if punchList {
                                Button("Add Punch-list Item") { startDraft(addingItem: true) }
                            }
                            if !inspectionPunchList {
                                Button("Add Update Note") { startDraft(addingItem: false) }
                            }
                        }
                    }
                    .disabled(saving)
                }
                if !punchList && rows.isEmpty { Text("No update notes yet.").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        if punchList, let completed = row.value["completed"] as? Bool {
                            let name = row.text("name")
                            Button {
                                Task { await setCompleted(row, completed: !completed) }
                            } label: {
                                Label(itemTitle(row),
                                      systemImage: completed ? "checkmark.square.fill" : "square")
                                    .fontWeight(.semibold)
                                    .strikethrough(completed)
                            }
                            .buttonStyle(.borderless)
                            .disabled(!canAdd || saving)
                            .accessibilityAddTraits(completed ? .isSelected : [])
                            if !name.isEmpty {
                                Text("**Location:** \(row.text("location"))")
                                Text("**Reason:** \(row.text("text"))")
                            }
                        } else {
                            Text(row.text("text"))
                            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(row.text("createdAt")) {
                                Text((punchList ? "Update note · " : "") + date.formatted(date: .abbreviated, time: punchList ? .shortened : .omitted))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let numbers = row.value["punchItemNumbers"] as? [Int], !numbers.isEmpty {
                                Text("Punch-list items: " + numbers.map { String(format: "%03d", $0) }.joined(separator: ", "))
                                    .font(.subheadline)
                            }
                        }
                    }
                }
            } else if let loadError {
                Text(loadError).foregroundStyle(.red)
                Button("Retry") { Task { await load() } }
            } else {
                ProgressView(punchList ? "Loading punch-list…" : "Loading update notes…")
            }
            if let projectID {
                ProjectWorkOrdersSection(session: session, membership: membership, projectID: projectID)
            }
        }
        .workspaceSurface()
        .navigationTitle(title)
        .task { await load() }
    }

    private func load() async {
        loadError = nil
        do {
            let result = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership)
            }
            rows = try APIClient.operationRows(result)
        } catch is CancellationError {
            return
        } catch {
            loadError = (error as? APIError)?.message ?? (punchList ? "Could not load the punch-list." : "Could not load update notes.")
        }
    }

    private func startDraft(addingItem: Bool) {
        self.addingItem = addingItem
        requestID = UUID()
        note = ""
        selectedItemNumbers = []
        itemName = ""
        itemLocation = ""
        saveError = nil
    }

    private func setCompleted(_ item: OperationRow, completed: Bool) async {
        guard canAdd, punchList, !saving else { return }
        saving = true
        statusError = nil
        defer { saving = false }
        let itemPath = "\(path)/\(item.id)"
        do {
            let result = try await session.business { api, token in
                try await api.operation(itemPath, token: token, membership: membership, method: "PATCH", body: ["completed": completed])
            }
            guard let value = result as? [String: Any] else { throw APIError.invalidResponse }
            rows = rows?.map { $0.id == item.id ? OperationRow(value: value) : $0 }
        } catch is CancellationError {
            return
        } catch {
            statusError = (error as? APIError)?.message ?? "Could not update the item."
        }
    }

    private func save() async {
        guard canAdd, let requestID, validNote, !saving else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        var draft: [String: Any] = ["id": requestID.uuidString, "text": note]
        if addingItem {
            draft["kind"] = "item"
            draft["name"] = itemName
            draft["location"] = itemLocation
        } else if punchList && !inspectionPunchList {
            draft["punchItemNumbers"] = selectedItemNumbers.sorted()
        }
        let body = draft
        do {
            let result = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership, method: "POST", body: body)
            }
            guard let value = result as? [String: Any] else { throw APIError.invalidResponse }
            let saved = OperationRow(value: value)
            rows = [saved] + (rows ?? []).filter { $0.id != saved.id }
            self.requestID = nil
        } catch is CancellationError {
            return
        } catch {
            saveError = (error as? APIError)?.message ?? (addingItem ? "Could not save the punch-list item." : "Could not save the update note.")
        }
    }
}

private struct ProjectDocuments: View {
    @ObservedObject var session: Session
    let membership: String
    let project: OperationRow
    let canCreate: Bool
    let canWriteEstimates: Bool
    let canDelete: Bool
    @State private var deleteSuccess: String?
    @State private var documentRevision = 0
    @State private var openingDraft = false
    @State private var pickingEstimate = false
    @State private var savedDraftID: Int?
    @State private var kind = ""
    @State private var search = ""

    var body: some View {
        List {
            if canCreate {
                Button("New Estimate") {
                    savedDraftID = nil
                    openingDraft = true
                }
                Button("Add Existing Estimate") { pickingEstimate = true }
            }
            Picker("Document type", selection: $kind) {
                Text("All").tag(""); Text("Estimate").tag("estimate"); Text("Draft").tag("draft")
                Text("Invoice").tag("invoice"); Text("Change order").tag("change-order")
            }
            DocumentResults(session: session, membership: membership, search: search,
                            kind: kind.isEmpty ? nil : kind, dashboard: false, canWriteEstimates: canWriteEstimates, projectID: project.id, canDelete: canDelete, deleteSuccess: $deleteSuccess)
                .id(documentRevision)
        }
        .navigationDestination(isPresented: $openingDraft) {
            if let savedDraftID {
                DocumentDetail(session: session, membership: membership, id: savedDraftID, canWriteEstimates: canWriteEstimates)
            } else {
                DraftEditorView(session: session, membership: membership, id: nil, project: project) { id in
                    documentRevision += 1
                    savedDraftID = id
                }
            }
        }
        .sheet(isPresented: $pickingEstimate) {
            ExistingProjectEstimatePicker(session: session, membership: membership, projectID: project.id) {
                kind = ""
                search = ""
                documentRevision += 1
                pickingEstimate = false
            }
        }
        .searchable(text: $search, prompt: "Customer name")
        .safeAreaInset(edge: .top) {
            if let deleteSuccess {
                HStack {
                    Label(deleteSuccess, systemImage: "checkmark.circle")
                    Spacer()
                    Button { self.deleteSuccess = nil } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Dismiss success message")
                }
                .padding()
                .foregroundStyle(Color.green)
                .background(.regularMaterial)
            }
        }
        .workspaceSurface().navigationTitle("Project documents")
    }
}

private struct ExistingProjectEstimatePicker: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: Session
    let membership: String
    let projectID: String
    let onAdded: () -> Void
    @State private var rows: [Document] = []
    @State private var selected: Int?
    @State private var hasMore = false
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(rows) { row in
                    Button {
                        selected = row.id
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(row.number)
                                Text("\(row.customerName ?? "Customer") · \(row.estimateState.capitalized)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected == row.id { Image(systemName: "checkmark") }
                        }
                    }
                    .accessibilityAddTraits(selected == row.id ? .isSelected : [])
                }
                if loading { ProgressView("Loading estimates…") }
                if let error {
                    Text(error).foregroundStyle(.red)
                    Button("Refresh estimates") { Task { await load(reset: true) } }
                } else if rows.isEmpty && !loading {
                    Text("No available estimates for this project’s client.")
                }
                if hasMore && !loading { Button("Load more") { Task { await load(reset: false) } } }
            }
            .disabled(saving || loading)
            .navigationTitle("Add Existing Estimate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Adding…" : "Add Estimate") { Task { await add() } }
                        .disabled(selected == nil || saving || loading)
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .task { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        loading = true
        error = nil
        if reset { rows = []; selected = nil; hasMore = false }
        defer { loading = false }
        let offset = rows.count
        do {
            let page = try await session.business { api, token in
                try await api.documents(accessToken: token, membership: membership, search: "", kind: nil,
                                        offset: offset, availableForProject: projectID)
            }
            rows += page
            hasMore = page.count == 25
        } catch is CancellationError {
            return
        } catch {
            self.error = (error as? APIError)?.message ?? "Could not load estimates."
        }
    }

    private func add() async {
        guard let selected, !saving else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            try await session.business { api, token in
                _ = try await api.operation("estimates/\(selected)", token: token, membership: membership,
                                            method: "PATCH", body: ["projectId": projectID, "attachToProject": true])
            }
            onAdded()
        } catch {
            self.error = (error as? APIError)?.message ?? "Could not add the estimate."
        }
    }
}

private struct ClaimsWorkspace: View {
    @ObservedObject var session: Session
    let membership: String
    let canWrite: Bool
    @State private var picking = false
    @State private var search = ""
    @State private var offset = 0
    @State private var page: ClaimJobsPage?
    @State private var error: String?
    @State private var retry = 0
    @State private var openedJob: Int?
    @State private var selectedEstimate: ClaimJobRow?

    var body: some View {
        List {
            WorkspaceHeader(title: "Claims", subtitle: "Find a job’s callback and repair history.")
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if let selectedEstimate, let documentId = selectedEstimate.documentId {
                Button("Choose a different job") { self.selectedEstimate = nil }
                Text(selectedEstimate.title).font(.headline)
                Text(selectedEstimate.summary).foregroundStyle(.secondary)
                DocumentClaims(session: session, membership: membership, target: .estimate(documentId), canWrite: canWrite) { jobId in
                    self.selectedEstimate = nil
                    showPicker(false)
                    openedJob = jobId
                }.id(documentId)
            } else {
                if picking { Button("Back to claims") { showPicker(false) } }
                TextField(picking ? "Find an estimate for this job" : "Search claims", text: $search,
                          prompt: Text("Client, address, project, or document number"))
                    .onChange(of: search) { _, _ in offset = 0 }
                if let error {
                    Text(error).foregroundStyle(.red)
                    Button("Retry") { retry += 1 }
                } else if let page {
                    if page.jobs.isEmpty { Text(picking ? "No active estimates match." : search.isEmpty ? "No claims yet." : "No matching claim histories.") }
                    ForEach(page.jobs) { row in
                        Button {
                            if picking { selectedEstimate = row } else { openedJob = row.jobId }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.title).font(.headline).foregroundStyle(.primary)
                                Text(row.summary).font(.subheadline).foregroundStyle(.secondary)
                                if let count = row.claimCount, let date = row.lastClaimAt {
                                    Text("\(count) \(count == 1 ? "callback" : "callbacks") · Last logged \(claimLoggedDate(date))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if offset > 0 { Button("Previous jobs") { offset -= 25 } }
                    if page.hasMore { Button("Next jobs") { offset += 25 } }
                } else {
                    ProgressView("Loading jobs…")
                }
            }
        }
        .workspaceSurface().navigationTitle("Claims")
        .toolbar {
            if canWrite && !picking {
                Button { showPicker(true) } label: { Label("New Claim", systemImage: "plus") }
            }
        }
        .navigationDestination(item: $openedJob) { id in
            ClaimJobView(session: session, membership: membership, jobId: id, canWrite: canWrite)
        }
        .task(id: "\(picking)|\(offset)|\(search)|\(retry)") { await load() }
    }

    private func showPicker(_ value: Bool) {
        picking = value
        search = ""
        offset = 0
    }

    private func load() async {
        page = nil
        error = nil
        do {
            if !search.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
            let result = try await session.business { api, token in
                try await api.claimJobs(accessToken: token, membership: membership, picking: picking, search: search, offset: offset)
            }
            try Task.checkCancellation()
            page = result
        } catch is CancellationError { }
        catch { if !Task.isCancelled { self.error = (error as? APIError)?.message ?? "Could not load jobs." } }
    }
}

private struct ClaimJobView: View {
    @ObservedObject var session: Session
    let membership: String
    let jobId: Int
    let canWrite: Bool

    var body: some View {
        List { DocumentClaims(session: session, membership: membership, target: .job(jobId), canWrite: canWrite) }
            .workspaceSurface().navigationTitle("Claim history")
    }
}

private func parseDocumentHistoryDate(_ value: String) -> Date? {
    (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
        ?? (try? Date.ISO8601FormatStyle().parse(value))
}

private func claimLoggedDate(_ value: String) -> String {
    let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value)) ?? (try? Date.ISO8601FormatStyle().parse(value))
    return date?.formatted(date: .abbreviated, time: .omitted) ?? String(value.prefix(10))
}

private struct DocumentClaims: View {
    @ObservedObject var session: Session
    let membership: String
    let target: ClaimTarget
    let canWrite: Bool
    var onSaved: ((Int) -> Void)?
    @State private var data: EstimateClaims?
    @State private var draft = EstimateClaimDraft()
    @State private var adding = false
    @State private var saving = false
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var reload = 0

    var body: some View {
        Section {
            if let job = data?.job {
                Text(job.title).font(.headline)
                Text(job.summary).foregroundStyle(.secondary)
                if let documentId = job.documentId {
                    NavigationLink("Open document Claims tab") {
                        DocumentDetail(session: session, membership: membership, id: documentId,
                                       canWriteEstimates: canWrite, selectedTab: "Claims")
                    }
                }
            } else if let data, !data.claims.isEmpty, onSaved == nil {
                NavigationLink("View all claims for this job") {
                    ClaimJobView(session: session, membership: membership, jobId: data.jobId, canWrite: canWrite)
                }
            }
            Text("Keep a record of each return visit and repair at this job site.")
                .foregroundStyle(.secondary)
            if adding && canWrite && data?.archived == false {
                Group {
                    TextField("Name", text: $draft.name, prompt: Text("e.g. Recurring roof leak"))
                    TextField("Location", text: $draft.location, prompt: Text("Where on the job site?"))
                    TextField("Issue description", text: $draft.issueDescription, prompt: Text("What went wrong on this visit?"), axis: .vertical)
                    TextField("Notes (optional)", text: $draft.notes, prompt: Text("How did you fix it?"), axis: .vertical)
                }
                .disabled(saving)
                if let saveError { Text(saveError).foregroundStyle(.red) }
                Button(saving ? "Saving…" : "Save claim") { Task { await save() } }.disabled(saving)
                Button("Cancel", role: .cancel) { adding = false }.disabled(saving)
            }
            if let loadError {
                Text(loadError).foregroundStyle(.red)
                Button("Retry") { reload += 1 }
            } else if let data {
                if data.claims.isEmpty { Text("No claims yet.").foregroundStyle(.secondary) }
                ForEach(data.claims) { claim in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(claim.name).font(.headline)
                        Text("Logged \(claimLoggedDate(claim.createdAt))")
                            .font(.caption).foregroundStyle(.secondary)
                        claimField("Location", claim.location)
                        claimField("Issue description", claim.issueDescription)
                        if !claim.notes.isEmpty { claimField("Notes", claim.notes) }
                    }
                    .padding(.vertical, 4)
                }
            } else {
                ProgressView("Loading claims…")
            }
        } header: {
            HStack {
                Text("Claims")
                Spacer()
                if canWrite && data?.archived == false {
                    Button {
                        draft = EstimateClaimDraft()
                        saveError = nil
                        adding = true
                    } label: {
                        Image(systemName: "plus").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Add claim")
                    .disabled(adding)
                }
            }
        }
        .task(id: reload) { await load() }
        .onAppear { if onSaved != nil && data == nil { adding = true } }
    }

    private func claimField(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline.weight(.semibold))
            Text(value)
        }
    }

    private func load() async {
        loadError = nil
        do {
            let result = try await session.business { api, token in
                try await api.claims(accessToken: token, membership: membership, target: target)
            }
            try Task.checkCancellation()
            data = result
        } catch is CancellationError { }
        catch { loadError = (error as? APIError)?.message ?? "Could not load claims. Try again." }
    }

    private func save() async {
        guard !saving, canWrite, data?.archived == false else { return }
        var claim = draft
        claim.name = claim.name.trimmingCharacters(in: .whitespacesAndNewlines)
        claim.location = claim.location.trimmingCharacters(in: .whitespacesAndNewlines)
        claim.issueDescription = claim.issueDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        claim.notes = claim.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !claim.name.isEmpty, !claim.location.isEmpty, !claim.issueDescription.isEmpty else {
            saveError = "Enter a name, location, and issue description."
            return
        }
        guard claim.name.utf16.count <= 200, claim.location.utf16.count <= 500,
              claim.issueDescription.utf16.count <= 5000, claim.notes.utf16.count <= 5000 else {
            saveError = "Use up to 200 characters for the name, 500 for the location, and 5,000 each for the issue description and notes."
            return
        }
        saving = true
        saveError = nil
        defer { saving = false }
        do {
            let saved = try await session.business { api, token in
                try await api.createClaim(accessToken: token, membership: membership, target: target, draft: claim)
            }
            data?.claims.removeAll { $0.id == saved.id }
            data?.claims.insert(saved, at: 0)
            adding = false
            if let jobId = data?.jobId { onSaved?(jobId) }
        } catch APIError.conflict {
            saveError = "This claim was already saved with different details. Reopen Claims to view it."
        } catch {
            saveError = (error as? APIError)?.message ?? "Could not save the claim. Try again."
        }
    }
}

private struct DocumentDetail: View {
    @Environment(\.canViewEstimateProject) private var canViewProject
    @ObservedObject var session: Session
    let membership: String
    let id: Int
    let canWriteEstimates: Bool
    @State private var document: Document?
    @State private var error: String?
    @State private var loading = false
    @State private var acting = false
    @State private var approver = ""
    @State private var approvalReason = ""
    @State private var approvalDate = ""
    @State private var actionMessage: String?
    @State private var customerURL: URL?
    @State private var revokeWarning = false
    @State var selectedTab = "Estimate"
    private var tabs: [String] {
        ["Estimate", "Client View"] + (document?.estimateState == "change-order" ? [] : ["Change Orders"]) + ["Payments", "Timeline", "Claims", "Communication", "History"]
    }
    var body: some View {
        VStack(spacing: 0) {
            if document != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(tabs, id: \.self) { tab in
                            Button { selectedTab = tab } label: {
                                VStack(spacing: 10) {
                                    Text(tab == "Estimate" && document?.estimateState == "invoice" ? "Invoice" : tab)
                                        .font(.subheadline.weight(selectedTab == tab ? .semibold : .regular))
                                        .padding(.horizontal, 16)
                                    Rectangle().fill(selectedTab == tab ? WorkspaceDesign.primary : Color.clear).frame(height: 2)
                                }.padding(.top, 14)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(selectedTab == tab ? WorkspaceDesign.primary : Color.secondary)
                            .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                        }
                    }
                }.background(Color.white)
                Divider()
            }

        List {
            if loading { ProgressView("Loading document…") }
            if let error { Text(error); Button("Retry") { Task { await load() } } }
            if let document {
                WorkspaceHeader(title: document.number, subtitle: "\(document.estimateState.capitalized) · \(amount(document.total))")
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                if canViewProject, let projectID = document.projectId, !projectID.isEmpty {
                    NavigationLink(value: LinkedProjectRoute(id: projectID)) {
                        Text("View project")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(WorkspaceDesign.orange, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
                if selectedTab == "Estimate" {
                Section(document.number) {
                    if !loading {
                        NavigationLink("Edit document") { DraftEditorView(session: session, membership: membership, id: document.id) }
                    }
                    Text(document.customerName ?? "Customer")
                    LabeledContent("Type", value: document.estimateState.capitalized)
                    LabeledContent("Client status", value: document.clientState ?? "Not sent")
                    if let description = document.projectDescription, !description.isEmpty { Text(description) }
                    if let date = document.validUntil { LabeledContent("Valid until", value: date) }
                }
                Section("Document actions") {
                    if document.collectionHold == true { Text("Collection is on hold pending approval of revision \(document.currentRevision ?? 0).").foregroundStyle(.orange) }
                    Button("Send / resend email") { Task { await act("send-email") } }
                    Button("Prepare customer link / checkout") { Task { await act("share-link") } }
                    if let customerURL { Link("Open customer view / checkout", destination: customerURL); ShareLink(item: customerURL) }
                    if document.estimateState == "draft" || document.estimateState == "estimate" { Button("Issue linked invoice") { Task { await act("issue-invoice") } } }
                    Button("Revoke customer links", role: .destructive) { revokeWarning = true }
                    if let actionMessage { Text(actionMessage) }
                    if acting { ProgressView() }
                }.disabled(acting)
                if (document.collectionHold == true || document.clientState != "accepted") && document.estimateState != "invoice" {
                    Section("Record off-app client approval") {
                        TextField("Client approver name", text: $approver)
                        TextField("Edit reason and approval evidence", text: $approvalReason, axis: .vertical)
                        TextField("Approval date (YYYY-MM-DD)", text: $approvalDate)
                        Button("Record approval") { Task { await act("record-approval", body: ["expectedRevision": document.currentRevision ?? 0, "approverName": approver, "reason": approvalReason, "approvalDate": approvalDate]) } }
                          .disabled(acting || approver.isEmpty || approvalReason.isEmpty || approvalDate.isEmpty)
                    }
                }
                Section("Line items") {
                    ForEach(document.lineItems ?? []) { line in
                        VStack(alignment: .leading) {
                            Text(line.name ?? line.description ?? "Item")
                            if let description = line.description { Text(description).foregroundStyle(.secondary) }
                            if let quantity = line.quantity { Text("Quantity: \(quantity.description)") }
                            Text(amount(line.total))
                        }
                    }
                    if document.lineItems?.isEmpty != false { Text("No line items.") }
                }
                Section("Totals") {
                    LabeledContent("Subtotal", value: amount(document.subtotal))
                    LabeledContent("Tax", value: amount(document.tax))
                    LabeledContent("Total", value: amount(document.total))
                    Text("Amounts use the document's stored numeric values. Currency is not supplied by this document contract.").font(.caption).foregroundStyle(.secondary)
                }
                }
                if selectedTab == "Client View" {
                    Section("Client View") {
                        Text("Open the customer link to view the current customer-facing document.")
                        Button("Prepare customer link") { Task { await act("share-link") } }.disabled(acting)
                        if let customerURL { Link("Open customer view", destination: customerURL); ShareLink(item: customerURL) }
                        if let actionMessage { Text(actionMessage) }
                    }
                }
                if selectedTab == "Claims" {
                    DocumentClaims(session: session, membership: membership, target: .estimate(document.id), canWrite: canWriteEstimates)
                        .id(document.id)
                }
                if selectedTab == "History" {
                    let events = document.revisionsHistory ?? []
                    let days = Dictionary(grouping: events) { event in
                        parseDocumentHistoryDate(event.date).map { Calendar.current.startOfDay(for: $0) }
                    }
                    if events.isEmpty {
                        Text("No revision history yet.").foregroundStyle(.secondary)
                    }
                    ForEach(days.keys.sorted { ($0 ?? .distantFuture) < ($1 ?? .distantFuture) }, id: \.self) { day in
                        Section(day?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown date") {
                            ForEach(Array((days[day] ?? []).enumerated()), id: \.offset) { _, event in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(event.changes)
                                    let timestamp = parseDocumentHistoryDate(event.date)
                                    Text("\(event.modifiedByName ?? "Actor recorded") · \(timestamp?.formatted(date: .omitted, time: .shortened) ?? event.date)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    ForEach(Array((event.details?.historyChanges ?? []).enumerated()), id: \.offset) { _, change in
                                        let removed = change.kind == "removed"
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(removed ? "Removed" : "Added").fontWeight(.semibold)
                                            Text(change.label).strikethrough(removed)
                                            if let quantity = change.quantity, let unitPrice = change.unitPrice, let total = change.total {
                                                Text("\(quantity.formatted()) × \(unitPrice.formatted(.currency(code: "USD"))) = \(total.formatted(.currency(code: "USD")))")
                                                    .strikethrough(removed)
                                            }
                                            if let notes = change.notes, !notes.isEmpty { Text(notes) }
                                        }
                                        .font(.subheadline)
                                        .padding(.leading, 8)
                                        .overlay(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 1)
                                                .fill(removed ? Color.red : Color.green)
                                                .frame(width: 2)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if selectedTab == "Timeline" {
                    let views = document.customerViews ?? []
                    Section("Viewed by Customer") {
                        Label(views.contains { $0.matchesCurrent == true } ? "Current version viewed" : "Current version awaiting a view", systemImage: "eye")
                            .foregroundStyle(.purple)
                        if views.isEmpty { Text("No customer views recorded yet.").foregroundStyle(.secondary) }
                        ForEach(views) { view in
                            let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(view.viewedAt)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(date?.formatted(date: .abbreviated, time: .standard) ?? view.viewedAt)
                                Text(view.matchesCurrent.map { $0 ? "Current version" : "Earlier version" } ?? "Version unavailable")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Section("Timeline") {
                        if let date = document.validUntil { LabeledContent("Valid until", value: date) }
                        Text("Milestone scheduling is available in the web app.").foregroundStyle(.secondary)
                    }
                }
                if ["Change Orders", "Payments", "Communication"].contains(selectedTab) {
                    Section(selectedTab) {
                        Text("Manage \(selectedTab.lowercased()) for this document in the web app.").foregroundStyle(.secondary)
                        if selectedTab == "Payments" {
                            Button("Prepare customer link / checkout") { Task { await act("share-link") } }.disabled(acting)
                            if let customerURL { Link("Open customer checkout", destination: customerURL) }
                            if let actionMessage { Text(actionMessage) }
                        }
                    }
                }
            }
        }
        }.workspaceSurface().navigationTitle(document?.number ?? "Document")
            .confirmationDialog("Revoke all existing customer links?", isPresented: $revokeWarning) {
                Button("Revoke links", role: .destructive) { Task { await act("revoke-links") } }
            }
            .task { await load() }
            .refreshable { await load() }
            .task(id: selectedTab) {
                guard selectedTab == "Timeline" else { return }
                while !Task.isCancelled {
                    if !loading, !acting, let latest = try? await session.business({ api, token in
                        try await api.document(accessToken: token, membership: membership, id: id)
                    }), !Task.isCancelled, !loading, !acting {
                        document = latest
                    }
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                }
            }
            .toolbar { Button("Refresh") { Task { await load() } }.disabled(loading) }
    }
    private func act(_ action: String, body: [String: Any] = [:]) async {
        guard !acting else { return }
        acting = true; actionMessage = nil; customerURL = nil
        defer { acting = false }
        do {
            let result = try await session.business { api, token in try await api.documentAction(accessToken: token, membership: membership, id: id, action: action, body: body) }
            if action == "share-link", let value = result["url"] as? String { customerURL = URL(string: value) }
            actionMessage = action == "send-email" ? "Email accepted for delivery. Inbox receipt still needs verification." : action == "issue-invoice" ? "Linked invoice created. Open it from Invoices." : action == "revoke-links" ? "Customer links revoked." : action == "record-approval" ? "Client approval recorded. Refresh to verify collection status." : "Customer link ready."
            if action == "record-approval" { approver = ""; approvalReason = ""; approvalDate = "" }
            await load()
        } catch { actionMessage = (error as? APIError)?.message ?? "The action was not confirmed. Refresh before retrying." }
    }
    private func load() async {
        guard !loading else { return }
        loading = true; document = nil; error = nil
        defer { loading = false }
        do { document = try await session.business { api, token in try await api.document(accessToken: token, membership: membership, id: id) } }
        catch is CancellationError { }
        catch { self.error = (error as? APIError)?.message ?? "Document could not be loaded. Check your connection and retry." }
    }
}

private func amount(_ value: Decimal?) -> String {
    guard let value else { return "Amount unavailable" }
    return value.formatted(.number.precision(.fractionLength(2)))
}


private struct DraftEditorView: View {
    @ObservedObject var session: Session
    let membership: String
    let id: Int?
    var project: OperationRow? = nil
    var onSaved: ((Int) -> Void)? = nil
    @State private var draft = DraftEditor()
    @State private var busy = false
    @State private var ready = false
    @State private var error: String?
    @State private var saved = false
    @State private var reloadWarning = false
    @State private var showCustomers = false
    @State private var importingCollection = false
    @State private var addingCompanyContact = false
    @State private var contact: [String: String] = [:]
    @State private var contactError: String?
    @State private var contactNotice: String?
    var body: some View {
        Form {
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if let contactNotice { Text(contactNotice).foregroundStyle(.green) }
            if saved { Text("Saved. Reopen the document to verify totals and approval status.").foregroundStyle(.green) }
            if ready {
                Section("Customer") {
                    Button("Select saved client or contact") { showCustomers = true }
                    if draft.canAddCompanyContact {
                        Button("Add company contact") { contact = [:]; contactError = nil; addingCompanyContact = true }
                        if !draft.pendingCompanyContacts.isEmpty {
                            Text("New contacts will be added to the company when you save.").foregroundStyle(.secondary)
                            ForEach(draft.pendingCompanyContacts.indices, id: \.self) { index in
                                let entry = draft.pendingCompanyContacts[index]
                                let name = ["name", "email", "phone", "note"].compactMap { entry[$0] }.first { !$0.isEmpty } ?? "Contact"
                                Button("Remove new contact: \(name)", role: .destructive) {
                                    draft.removePendingCompanyContact(at: index)
                                }
                            }
                        }
                    }
                    TextField("Customer name", text: $draft.customer)
                    TextField("Email (optional)", text: $draft.email).textInputAutocapitalization(.never).keyboardType(.emailAddress)
                    TextField("Scope description", text: $draft.description, axis: .vertical)
                    TextField("Tax percent", text: Binding(get: { String(describing: draft.payload["taxRate"] ?? 0) }, set: { draft.payload["taxRate"] = $0 })).keyboardType(.decimalPad)
                }
                Section("Line items") {
                    ForEach(draft.lines.indices, id: \.self) { index in
                        VStack(alignment: .leading) {
                            TextField("Description", text: line(index, "description"))
                            TextField("Quantity", text: line(index, "quantity")).keyboardType(.decimalPad)
                            TextField("Unit price (negative for discount)", text: line(index, "unitPrice")).keyboardType(.numbersAndPunctuation)
                            Button("Remove line", role: .destructive) { draft.lines.remove(at: index) }
                        }
                    }
                    Button("Add discount / surcharge (negative for discount)") { draft.lines.append(["description":"Discount / surcharge","type":"custom","quantity":1,"unitPrice":0,"adjustmentKind":"group"]) }
                    Button("Import collection") { importingCollection = true }
                    Button("Add manual line") { draft.lines.append(["description": "", "quantity": 1, "unitPrice": 0, "type": "manual"]) }
                }
                Button(busy ? "Saving…" : "Save document") { Task { await save() } }.disabled(busy)
            }
            if busy { ProgressView() }
            if id != nil {
                Button("Reload stored draft") { reloadWarning = true }.disabled(busy)
            }
        }
        .disabled(busy)
        .sheet(isPresented: $importingCollection) { NativeCollectionImportPicker(session: session,membership: membership) { lines in draft.lines.append(contentsOf:lines); importingCollection = false; saved = false } }
        .sheet(isPresented: $showCustomers) {
            CustomerPicker(session: session, membership: membership) { customer, contact in
                draft.select(customer, contact: contact); saved = false; showCustomers = false
            }
        }
        .sheet(isPresented: $addingCompanyContact) {
            NavigationStack {
                Form {
                    if let contactError { Text(contactError).foregroundStyle(.red) }
                    TextField("Name", text: contactField("name"))
                    TextField("Phone", text: contactField("phone")).keyboardType(.phonePad)
                    TextField("Email", text: contactField("email")).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    if invalidContactEmail { Text("Enter a valid email address.").foregroundStyle(.red) }
                    TextField("Note", text: contactField("note"))
                }
                .disabled(busy)
                .interactiveDismissDisabled(busy)
                .navigationTitle("Add company contact")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { addingCompanyContact = false }.disabled(busy)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(busy ? "Saving…" : "Add") { Task { await addContact() } }
                            .disabled(busy || invalidContactEmail || contact.values.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    }
                }
            }
        }
        .task(id: contactNotice) {
            guard contactNotice != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { contactNotice = nil }
        }
        .workspaceSurface().navigationTitle(id == nil ? "Estimate draft" : "Edit document")
        .onChange(of: draft.customer) { _, _ in saved = false }
        .confirmationDialog("Discard local edits and reload?", isPresented: $reloadWarning) {
            Button("Discard edits and reload", role: .destructive) { Task { await load() } }
        }
        .task { if !ready { await load() } }
    }
    private func addContact() async {
        guard let clientID = draft.payload["customerId"] as? String else { return }
        busy = true
        contactError = nil
        defer { busy = false }
        let newContact = ["name": contact["name"] ?? "", "phone": contact["phone"] ?? "",
                          "email": contact["email"] ?? "", "note": contact["note"] ?? ""]
        let additions = draft.pendingCompanyContacts + [newContact]
        do {
            let result = try await session.business { api, token in
                try await api.appendCompanyContacts(accessToken: token, membership: membership,
                                                    clientID: clientID, contacts: additions)
            }
            draft.addCompanyContact(newContact)
            draft.payload.removeValue(forKey: "companyContactAdditions")
            contactNotice = result.message
            saved = false
            addingCompanyContact = false
        } catch {
            contactError = (error as? APIError)?.message ?? "Could not confirm the company contact save. Your details are preserved. Retry to confirm."
        }
    }
    private var invalidContactEmail: Bool {
        let email = (contact["email"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !email.isEmpty && email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) == nil
    }
    private func contactField(_ key: String) -> Binding<String> {
        Binding(get: { contact[key] ?? "" }, set: { contact[key] = $0 })
    }
    private func line(_ index: Int, _ key: String) -> Binding<String> {
        Binding(get: { String(describing: draft.lines[index][key] ?? "") }, set: { draft.lines[index][key] = $0; saved = false })
    }
    private func load() async {
        busy = true; error = nil; saved = false
        defer { busy = false }
        guard let id else {
            if let project {
                let site = OperationRow(value: project.value["serviceAddress"] as? [String: Any] ?? [:])
                draft.payload["projectId"] = project.id
                draft.payload["customerId"] = project.text("clientId")
                draft.customer = project.text("clientName")
                draft.email = project.text("clientEmail")
                draft.payload["customerPhone"] = project.text("clientPhone")
                draft.payload["serviceAddress"] = site.text("address")
                draft.payload["serviceAddress2"] = site.text("address2")
                draft.payload["serviceCity"] = site.text("city")
                draft.payload["serviceState"] = site.text("state")
                draft.payload["serviceZipCode"] = site.text("zipCode")
            }
            ready = true
            return
        }
        do { draft = try await session.business { api, token in try await api.draft(accessToken: token, membership: membership, id: id) }; ready = true }
        catch { self.error = (error as? APIError)?.message ?? "Could not load draft. Retry when connected." }
    }
    private func save() async {
        busy = true; error = nil; saved = false
        defer { busy = false }
        do {
            let value = draft
            draft = try await session.business { api, token in try await api.saveDraft(accessToken: token, membership: membership, draft: value) }
            contactNotice = draft.companyContactNotice
            saved = true
            if let id = draft.id { onSaved?(id) }
        } catch { self.error = (error as? APIError)?.message ?? "Save was not confirmed. Your edits are preserved. Reopen the document before retrying an uncertain create." }
    }
}


private struct CustomerPicker: View {
    @ObservedObject var session: Session
    let membership: String
    let select: (NativeCustomer, [String: Any]?) -> Void
    @State private var search = ""
    @State private var rows: [NativeCustomer] = []
    @State private var more = false
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                ForEach(rows) { row in
                    Button(row.name) { select(row, nil) }
                    ForEach(row.contacts.indices, id: \.self) { index in
                        Button("\(row.name) — \(row.contacts[index]["name"] as? String ?? "Contact")") { select(row, row.contacts[index]) }
                    }
                }
                if busy { ProgressView() }
                if let error { Text(error) }
                if !busy && rows.isEmpty { Text("No matching clients.") }
                Button("Search / retry") { Task { await load(reset: true) } }.disabled(busy)
                if more { Button("Load more") { Task { await load(reset: false) } }.disabled(busy) }
            }.workspaceSurface().navigationTitle("Select client")
             .searchable(text: $search)
             .task { await load(reset: true) }
        }
    }
    private func load(reset: Bool) async {
        guard !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        if reset { rows = []; more = false }
        let query = search, offset = rows.count
        do {
            let page = try await session.business { api, token in try await api.customers(accessToken: token, membership: membership, search: query, offset: offset) }
            rows.append(contentsOf: page.clients.filter { row in !rows.contains { $0.id == row.id } }); more = page.more
        } catch { self.error = (error as? APIError)?.message ?? "Clients could not be loaded. Retry when connected." }
    }
}

private enum OperationalModule: String, CaseIterable, Identifiable {
    case products, labor, tools, equipment, collections, purchasing, workOrders, assignedJobs
    var id: String { rawValue }
    var title: String {
        switch self {
        case .workOrders: return "Work orders"
        case .assignedJobs: return "My assigned jobs"
        case .purchasing: return "Purchasing"
        default: return rawValue.capitalized
        }
    }
    var path: String {
        switch self {
        case .collections: return "collections"
        case .purchasing: return "purchase-orders"
        case .workOrders: return "work-orders"
        case .assignedJobs: return "employee/work-orders"
        default: return "inventory/\(rawValue)"
        }
    }
    var inventory: Bool { [.products,.labor,.tools,.equipment].contains(self) }
}

private struct ProjectWorkOrderRow: View {
    let row: OperationRow

    var body: some View {
        let created = row.text("createdAt")
        let estimate = row.text("estimateNumber")
        let status = row.text("status").replacingOccurrences(of: "-", with: " ").capitalized
        VStack(alignment: .leading, spacing: 5) {
            Text(row.title).font(.headline)
            if !row.text("customerName").isEmpty { Text(row.text("customerName")).font(.body) }
            Text([created.isEmpty ? "Date unavailable" : claimLoggedDate(created),
                  estimate.isEmpty ? "" : "Estimate \(estimate)"].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(status.isEmpty ? "Status unavailable" : status)
                .font(.subheadline).foregroundStyle(WorkspaceDesign.primary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(WorkspaceDesign.orange.opacity(0.1)).clipShape(Capsule())
        }
        .contentShape(Rectangle())
    }
}

private struct OperationalBrowser: View {
    @ObservedObject var session: Session
    let membership: String
    let module: OperationalModule
    var projectID: String? = nil
    @State private var rows: [OperationRow] = []
    @State private var error: String?
    @State private var loading = false
    @State private var search = ""
    @State private var status = ""
    private var projectWorkOrders: Bool { projectID != nil && module == .workOrders }
    @State private var creating = false
    @State private var more = false
    private var visibleRows: [OperationRow] {
        guard module.inventory else { return rows }
        return rows.filter { !session.inventoryItemHidden("\(module.path)/\($0.id)", membership: membership) }
    }
    private var matchingRows: [OperationRow] {
        visibleRows.filter { row in
            (search.isEmpty || row.title.localizedCaseInsensitiveContains(search)) &&
                (!projectWorkOrders || status.isEmpty || row.text("status") == status)
        }
    }
    var body: some View {
        List {
            WorkspaceHeader(title: module.title, subtitle: module.inventory ? "Inventory and pricing" : "Manage your company records", accent: WorkspaceDesign.accent(module.rawValue))
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if module == .collections {
                NavigationLink("AI collection assistant") { NativeAICollectionView(session: session, membership: membership) }
            }
            if projectWorkOrders {
                Picker("Status", selection: $status) {
                    Text("All work orders").tag("")
                    ForEach(["pending", "in-progress", "review", "revisions", "completed", "cancelled"], id: \.self) { value in
                        Text(value.replacingOccurrences(of: "-", with: " ").capitalized).tag(value)
                    }
                }
            }
            if loading { ProgressView("Loading…") }
            if let error { Text(error).foregroundStyle(.red); Button("Retry") { Task { await load() } } }
            if module.inventory {
                let errors = session.inventoryDeleteErrors(module.path, membership: membership)
                if !errors.isEmpty { Text(errors.joined(separator: "\n")).foregroundStyle(.red) }
            }
            if visibleRows.isEmpty && !loading && error == nil { Text(projectID == nil ? "No items in this company." : "No linked records.") }
            if more && !loading { Button("Load more") { Task { await load(reset:false) } } }
            if projectWorkOrders && !visibleRows.isEmpty && matchingRows.isEmpty && !loading && error == nil {
                Text("No matching work orders.")
            }
            ForEach(matchingRows) { row in
                NavigationLink {
                    OperationalDetail(session: session, membership: membership, module: module, id: row.id)
                } label: {
                    if projectWorkOrders {
                        ProjectWorkOrderRow(row: row)
                    } else {
                        VStack(alignment: .leading) {
                            Text(row.title)
                            Text(row.text("status")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .workspaceSurface().navigationTitle(module.title).searchable(text: $search)
        .toolbar {
            if projectID == nil && (module.inventory || module == .collections || module == .purchasing) {
                Button("Create") { creating = true }
            }
        }
        .sheet(isPresented: $creating, onDismiss: { Task { await load() } }) {
            NavigationStack { OperationalEditor(session: session, membership: membership, module: module, row: nil) }
        }
        .task { await load() }.refreshable { await load() }
    }
    private func load(reset:Bool = true) async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let offset = reset ? 0 : rows.count
            var target = module.path
            if let projectID {
                var url = URLComponents()
                url.path = target
                url.queryItems = [URLQueryItem(name: "projectId", value: projectID)]
                if module == .purchasing {
                    url.queryItems?.append(contentsOf: [URLQueryItem(name: "limit", value: "25"), URLQueryItem(name: "offset", value: String(offset))])
                }
                target = url.string ?? target
            } else if module == .purchasing {
                target += "?limit=25&offset=\(offset)"
            }
            let page = try await session.business { api, token in
                try APIClient.operationRows(await api.operation(target, token: token, membership: membership))
            }
            if reset { rows = page } else { rows.append(contentsOf:page.filter { item in !rows.contains { $0.id == item.id } }) }
            more = module == .purchasing && page.count == 25
        } catch { rows = []; more = false; self.error = (error as? APIError)?.message ?? "Unable to load. Check your connection and retry." }
    }
}

private extension Dictionary where Key == String, Value == Any {
    var storeImportIdentity: String { self["itemId"] as? String ?? "" }
}

private struct OperationalEditor: View {
    @ObservedObject var session: Session
    let membership: String
    let module: OperationalModule
    let row: OperationRow?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var price = "0"
    @State private var storeQuery = ""
    @State private var storeResults: [[String: Any]]?
    @State private var imported: [String: Any]?
    @State private var storeLoading = false
    @State private var storeURL: URL?
    @State private var sku = ""
    @State private var vendor = ""
    @State private var quantity = "1"
    @State private var kind = "product"
    @State private var reference = ""
    @State private var inventory: [OperationRow] = []
    @State private var hierarchy: [String:String] = [:]
    @State private var busy = false
    @State private var error: String?
    @State private var requestID = UUID().uuidString.lowercased()
    var body: some View {
        Form {
            if let error { Text(error).foregroundStyle(.red) }
            if module == .products && row == nil {
                Section("Add From Store") {
                    TextField("Home Depot name, SKU, or link", text: $storeQuery)
                    Button("Search Home Depot") { Task { await searchStore() } }
                        .disabled(storeLoading || busy || storeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if storeLoading { ProgressView("Searching Home Depot…") }
                    if let storeURL { Link("Open in Home Depot", destination: storeURL) }
                    if storeResults?.isEmpty == true { Text("No Home Depot products found.") }
                    ForEach(storeResults ?? [], id: \.storeImportIdentity) { product in
                        let title = product["name"] as? String ?? "Product"
                        if let existing = product["existingProductId"] as? NSNumber {
                            NavigationLink("\(title) (already in inventory)") {
                                OperationalDetail(session: session, membership: membership, module: .products, id: existing.stringValue)
                            }.disabled(busy)
                        } else {
                            Button(title) {
                                imported = product
                                name = product["name"] as? String ?? ""
                                description = product["description"] as? String ?? ""
                                sku = product["sku"] as? String ?? ""
                                price = (product["price"] as? NSNumber)?.stringValue ?? ""
                                storeResults = nil
                            }.disabled(busy)
                        }
                    }
                    if let imported {
                        let details = ["brand", "internetNumber", "modelNumber"].compactMap { imported[$0] as? String }.filter { !$0.isEmpty }
                        if !details.isEmpty { Text(details.joined(separator: " · ")) }
                        TextField("Supplier SKU", text: $sku)
                        if price.isEmpty { Text("Retail price unavailable.") }
                    }
                }
            }
            if module == .purchasing {
                TextField("Supplier", text: $vendor)
                Picker("Inventory type", selection: $kind) { Text("Product").tag("product"); Text("Tool").tag("tool"); Text("Equipment").tag("equipment"); Text("Manual").tag("manual") }
                if kind != "manual" {
                    Picker("Inventory item", selection: $reference) {
                        Text("Select item").tag("")
                        ForEach(inventory) { Text($0.title).tag($0.id) }
                    }
                }
                TextField("Quantity", text: $quantity).keyboardType(.decimalPad)
            }
            if module != .purchasing || kind == "manual" { TextField("Name", text: $name) }
            TextField("Description", text: $description, axis: .vertical)
            if module.inventory {
                Section("Inventory hierarchy") {
                    ForEach(Array(["trade","section","category","subcategory","type"].prefix(module == .labor ? 3 : module == .products ? 5 : 4).enumerated()), id: \.offset) { index, level in
                        InventoryHierarchyField(session:session,membership:membership,module:module,level:level,parent:index == 0 ? "" : hierarchy[["trade","section","category","subcategory","type"][index-1]] ?? "",selection:Binding(get:{hierarchy[level] ?? ""},set:{value in
                            hierarchy[level] = value
                            for child in ["trade","section","category","subcategory","type"].dropFirst(index+1) { hierarchy[child] = "" }
                        }))
                    }
                }
            }
            if module.inventory || (module == .purchasing && kind == "manual") {
                TextField("Unit price", text: $price).keyboardType(.decimalPad)
            }
            Button("Save") { Task { await save() } }.disabled(busy || storeLoading)
            if busy { ProgressView("Waiting for confirmation…") }
        }
        .workspaceSurface().navigationTitle(row == nil ? "Create \(module.title)" : "Edit \(module.title)")
        .toolbar { Button("Cancel") { dismiss() }.disabled(busy) }
        .task {
            name = row?.text("name") ?? ""; description = row?.text("description") ?? ""
            price = row?.text([.equipment,.tools].contains(module) ? "minimumCustomerCharge" : "unitPrice") ?? "0"
            if module == .labor { price = String(describing:(row?.value["flatRates"] as? [[String:Any]])?.first?["rate"] ?? 0) }
            if price.isEmpty { price = "0" }
            for level in ["trade","section","category","subcategory","type"] { hierarchy[level] = row?.text(level+"Id") ?? "" }
        }
        .task(id: kind) {
            guard module == .purchasing && kind != "manual" else { return }
            reference = ""
            do {
                inventory = try await session.business { api, token in
                    try APIClient.operationRows(await api.operation("inventory/\(kind == "product" ? "products" : kind == "tool" ? "tools" : "equipment")", token: token, membership: membership))
                }
            } catch { self.error = "Inventory could not be loaded. Retry selecting the inventory type." }
        }
    }
    private func searchStore() async {
        storeLoading = true; storeResults = nil; storeURL = nil; error = nil
        defer { storeLoading = false }
        let query = storeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let response = try await session.business { api, token in
                try await api.operation("inventory/store-search", token: token, membership: membership, method: "POST", body: ["store": "home_depot", "query": query])
            }
            storeResults = (response as? [String: Any])?["results"] as? [[String: Any]] ?? []
        } catch let failure as StoreLookupError {
            error = failure.message
            storeURL = failure.storeURL
        } catch { self.error = (error as? APIError)?.message ?? "Home Depot search failed." }
    }
    private func save() async {
        busy = true; error = nil; defer { busy = false }
        do {
            var body: [String: Any] = ["name": name, "description": description]
            if module == .collections { body["category"] = "General" }
            if module.inventory {
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let money = Decimal(string: imported != nil && price.isEmpty ? "0" : price), money >= 0 else { throw APIError.invalidDraft }
                for (level,id) in hierarchy { if let id = Int(id) { body[level+"Id"] = id } }
                if module == .labor {
                    var rates = row?.value["flatRates"] as? [[String:Any]] ?? []
                    if rates.isEmpty { rates.append(["name":"Standard","rate":NSDecimalNumber(decimal:money)]) }
                    else { rates[0]["rate"] = NSDecimalNumber(decimal:money) }
                    body["flatRates"] = rates
                }
                if module == .products {
                    body["unitPrice"] = NSDecimalNumber(decimal: money)
                    if let imported {
                        body["sku"] = sku
                        body["storeSource"] = imported
                        body["supplier"] = "Home Depot"
                        body["imageUrl"] = imported["imageUrl"] as? String
                        if !sku.isEmpty { body["skus"] = [["store": "Home Depot", "sku": sku]] }
                        if !price.isEmpty {
                            var entry: [String: Any] = ["store": "Home Depot", "price": NSDecimalNumber(decimal: money)]
                            entry["lastUpdated"] = (imported["observedAt"] as? String).map { String($0.prefix(10)) }
                            body["priceEntries"] = [entry]
                        }
                    }
                }
                if module == .equipment { body["minimumCustomerCharge"] = NSDecimalNumber(decimal: money); if row == nil { body["equipmentType"] = "owned"; body["status"] = "available" } }
                if module == .tools { body["minimumCustomerCharge"] = NSDecimalNumber(decimal: money) }
            }
            if module == .purchasing {
                guard let q = Double(quantity), q.isFinite, q > 0 else { throw APIError.invalidDraft }
                var line: [String: Any] = ["itemType": kind, "quantity": q]
                if kind == "manual" {
                    guard let amount = Double(price), amount.isFinite, amount >= 0 else { throw APIError.invalidDraft }
                    line["name"] = name; line["unitPrice"] = amount
                } else {
                    guard let id = Int(reference), id > 0 else { throw APIError.invalidDraft }; line["itemId"] = id
                }
                body = ["vendor": vendor, "notes": description, "idempotencyKey": requestID, "lineItems": [line]]
            }
            let payload = body
            _ = try await session.business { api, token in
                try await api.operation(module.path + (row.map { "/\($0.id)" } ?? ""), token: token, membership: membership, method: row == nil ? "POST" : "PATCH", body: payload)
            }
            dismiss()
        } catch { self.error = (error as? APIError)?.message ?? "Save was not confirmed. Your entries are preserved. Retry to confirm." }
    }
}

@MainActor
private final class ClockInLocation: NSObject, ObservableObject, @MainActor CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var completion: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func capture() async -> CLLocationCoordinate2D? {
        guard completion == nil else { return nil }
        return await withCheckedContinuation { continuation in
            completion = continuation
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
            default: finish(nil)
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                self?.finish(nil)
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard completion != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .denied, .restricted: finish(nil)
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last?.coordinate)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(nil) }

    private func finish(_ point: CLLocationCoordinate2D?) {
        completion?.resume(returning: point)
        completion = nil
    }
}

private struct OperationalDetail: View {
    @ObservedObject var session: Session
    let membership: String
    let module: OperationalModule
    let id: String
    var readOnlyPurchase = false
    @Environment(\.dismiss) private var dismiss
    @State private var row: OperationRow?
    @State private var busy = false
    @State private var error: String?
    @State private var editing = false
    @State private var delta = ""
    @State private var receiptQuantity = "1"
    @State private var receiptPrice = "0"
    @State private var supplier = ""
    @State private var requestID = UUID().uuidString.lowercased()
    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if busy { ProgressView("Waiting for confirmation…") }
            Button("Refresh") { Task { await load() } }.disabled(busy)
            if let row {
                Text(row.title).font(.title2)
                ForEach(["description","status","onHand","assigned","total","actualTotal","serviceAddress","needsManagerReview","estimateUpdatedAt"], id: \.self) { key in
                    if !row.text(key).isEmpty { LabeledContent(key, value: row.text(key)) }
                }
                if module.inventory || module == .collections { Button("Edit") { editing = true } }
                if module.inventory || module == .collections {
                    Button("Delete", role: .destructive) { confirmingDelete = true }
                }
                if module == .collections {
                    Button("Add / change inventory selection") { editingSelection = true }
                    Button("Add items with AI") { addingWithAI = true }
                    ForEach(items(row,"itemSelections")) { item in Text("\(item.text("itemName")) × \(item.text("quantity"))") }
                }
                if module == .products {
                    TextField("Stock change (+ or −)", text: $delta).keyboardType(.numbersAndPunctuation)
                    Button("Apply stock change") {
                        guard let change = Double(delta), change.isFinite, change != 0 else { error = "Enter a nonzero stock change."; return }
                        Task { await action("adjust-stock", body: ["onHandChange": change,"requestId":requestID]); if error == nil { delta = "" } }
                    }
                }
                if module == .purchasing {
                    if !readOnlyPurchase && row.text("status") == "draft" { Button("Submit order") { Task { await action("submit", body: ["version":row.value["version"] ?? 0]) } } }
                    if !readOnlyPurchase && ["draft","ordered","partially_received"].contains(row.text("status")) { Button("Cancel order",role:.destructive) { Task { await action("cancel",body:["version":row.value["version"] ?? 0]) } } }
                    if !readOnlyPurchase && ["ordered", "partially_received"].contains(row.text("status")) {
                        TextField("Actual supplier", text: $supplier)
                        TextField("Quantity received", text: $receiptQuantity).keyboardType(.decimalPad)
                        TextField("Actual unit price", text: $receiptPrice).keyboardType(.decimalPad)
                    }
                    ForEach(items(row,"lineItems")) { line in
                        Section(line.text("nameSnapshot").isEmpty ? line.title : line.text("nameSnapshot")) {
                            Text("Ordered \(line.text("quantity")); received \(line.text("quantityReceived"))")
                            if !readOnlyPurchase && ["ordered","partially_received"].contains(row.text("status")) {
                                Button("Receive this line") {
                                    guard let q = Double(receiptQuantity), q.isFinite, q > 0, let p = Double(receiptPrice), p.isFinite, p >= 0 else { error = "Enter valid receipt amounts."; return }
                                    Task { await action("receipts",body:["idempotencyKey":requestID,"supplier":supplier,"items":[["itemId":line.id,"quantityReceived":q,"actualUnitPrice":p]]]) }
                                }
                            }
                        }
                    }
                }
                if module == .workOrders {
                    Button("Manage assignments and schedule") { managing = true }
                    Button("Approve work order") { Task { await action("approval",body:["version":row.value["version"] ?? 0]) } }
                    Button("Complete approved work order") { Task { await action("complete",body:["version":row.value["version"] ?? 0]) } }
                }
                if module == .workOrders || module == .assignedJobs {
                    ForEach(items(row,"appointments")) { appointment in Text("\(appointment.text("scheduledDate")) — \(appointment.text("timezone")) — \(appointment.text("status"))") }
                    ForEach(items(row,"tasks")) { task in
                        Section(task.title) {
                            Text(task.text("description"))
                            TaskPhotoCapture(session: session, membership: membership, order: id, task: task.id, employee: module == .assignedJobs) { Task { await load() } }
                            ForEach(items(task,"media")) { photo in
                                if let url = URL(string:photo.text("url")), url.scheme == "https" { Link("View private task photo",destination:url) }
                                else { Text("Photo unavailable. Refresh its access or complete private-storage migration.").font(.caption) }
                            }
                            Text(task.value["isCompleted"] as? Bool == true ? "Completed" : "Open")
                            Button("Complete task") { Task { await complete(task, order: row) } }.disabled(task.value["isCompleted"] as? Bool == true)
                        }
                    }
                    if module == .assignedJobs {
                        ForEach(["clock-in","start-break","end-break","start-lunch","end-lunch","clock-out"],id:\.self) { command in
                            Button(command.replacingOccurrences(of:"-",with:" ").capitalized) {
                                Task {
                                    guard !busy else { return }
                                    var body: [String: Any] = [:]
                                    if command == "clock-in" {
                                        busy = true
                                        let locator = ClockInLocation()
                                        if let point = await locator.capture() {
                                            body["location"] = ["latitude": point.latitude, "longitude": point.longitude]
                                        }
                                    }
                                    await action("attendance/\(command)", body: body)
                                }
                            }
                        }
                    }
                }
            }
        }
        .disabled(busy).workspaceSurface().navigationTitle(module.title)
        .sheet(isPresented:$editing,onDismiss:{ Task { await load() } }) { NavigationStack { OperationalEditor(session:session,membership:membership,module:module,row:row) } }
        .sheet(isPresented:$managing,onDismiss:{ Task { await load() } }) { if let row { NavigationStack { WorkOrderManagement(session:session,membership:membership,order:row) { managing = false } } } }
        .sheet(isPresented:$editingSelection,onDismiss:{ Task { await load() } }) { if let row { NavigationStack { CollectionSelectionEditor(session:session,membership:membership,collection:row) { editingSelection = false } } } }
        .sheet(isPresented: $addingWithAI, onDismiss: { Task { await load() } }) {
            if let row, let collectionID = Int(id) {
                NavigationStack {
                    NativeAICollectionView(session: session, membership: membership, collectionID: collectionID, collectionName: row.title)
                }
            }
        }
        .confirmationDialog("Delete this item?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                if module.inventory {
                    session.deleteInventoryItem("\(module.path)/\(id)", membership: membership, name: row?.title ?? "this item")
                    dismiss()
                } else {
                    Task { await action("", method: "DELETE") }
                }
            }
        }
        .task { await load() }
    }
    @State private var confirmingDelete = false
    @State private var editingSelection = false
    @State private var addingWithAI = false
    @State private var managing = false
    private func items(_ row: OperationRow,_ key: String) -> [OperationRow] { (row.value[key] as? [[String:Any]] ?? []).map { OperationRow(value:$0) } }
    private func load() async {
        busy = true; defer { busy = false }
        do {
            let result = try await session.business { api, token in try await api.operation("\(module.path)/\(id)",token:token,membership:membership) }
            guard let object = result as? [String:Any] else { throw APIError.invalidResponse }
            row = OperationRow(value: object["job"] as? [String:Any] ?? object); error = nil
        } catch { row = nil; self.error = (error as? APIError)?.message ?? "Could not load this item. Retry refresh." }
    }
    private func action(_ command:String, method:String = "POST", body:[String:Any] = [:]) async {
        busy = true; error = nil
        do {
            _ = try await session.business { api, token in try await api.operation("\(module.path)/\(id)" + (command.isEmpty ? "" : "/\(command)"),token:token,membership:membership,method:method,body:body) }
            requestID = UUID().uuidString.lowercased()
            if method == "DELETE" { row = nil } else { await load() }
        } catch { self.error = (error as? APIError)?.message ?? "Action was not confirmed. Refresh or retry." }
        busy = false
    }
    private func complete(_ task: OperationRow, order: OperationRow) async {
        if module == .assignedJobs { await action("tasks/\(task.id)/complete"); return }
        let tasks = items(order,"tasks").map { item -> [String:Any] in
            var value = item.value
            if item.id == task.id { value["isCompleted"] = true }
            return value
        }
        await action("",method:"PATCH",body:["version":order.value["version"] ?? 0,"tasks":tasks])
    }
}

private struct TaskPhotoCapture: View {
    @ObservedObject var session: Session
    let membership: String
    let order: String
    let task: String
    let employee: Bool
    let confirmed: () -> Void
    @State private var showingCamera = false
    @State private var pending: PendingTaskPhoto?
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        VStack(alignment: .leading) {
            if let message { Text(message).font(.caption) }
            if let pending {
                Text("Photo ready for private upload")
                Button("Upload / retry photo") { Task { await upload(pending) } }.disabled(busy)
                Button("Discard photo",role:.destructive) { self.pending = nil }.disabled(busy)
            } else {
                Button("Take private task photo") { Task {
                    guard UIImagePickerController.isSourceTypeAvailable(.camera) else { message = "Camera unavailable on this device."; return }
                    let granted: Bool
                    if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { granted = true } else { granted = await AVCaptureDevice.requestAccess(for: .video) }
                    if granted { showingCamera = true } else { message = "Camera access denied. Enable camera access in Settings, then retry." }
                } }
            }
        }.sheet(isPresented: $showingCamera) {
            TaskCamera { image in
                showingCamera = false
                guard let image else { return }
                // Re-render pixels to remove location and camera metadata.
                let maxSide: CGFloat = 1600
                let scale = min(1, maxSide / max(image.size.width,image.size.height))
                let size = CGSize(width:image.size.width * scale,height:image.size.height * scale)
                let rendered = UIGraphicsImageRenderer(size:size).image { _ in image.draw(in:CGRect(origin:.zero,size:size)) }
                guard let data = rendered.jpegData(compressionQuality:0.8), let photo = try? PendingTaskPhoto(jpeg:data) else { message = "Photo must be 5 MB or smaller. Retake it."; return }
                pending = photo; message = nil
            }
        }
    }
    private func upload(_ photo: PendingTaskPhoto) async {
        busy = true; defer { busy = false }
        do {
            try await session.business { api, token in try await api.uploadTaskPhoto(token:token,membership:membership,order:order,task:task,employee:employee,photo:photo) }
            pending = nil; message = "Private photo saved."; confirmed()
        } catch { message = "Upload not confirmed. The photo is kept here; retry uses the same request ID." }
    }
}
private struct TaskCamera: UIViewControllerRepresentable {
    let completion: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController(); controller.sourceType = .camera; controller.delegate = context.coordinator; return controller
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (UIImage?) -> Void
        init(_ completion: @escaping (UIImage?) -> Void) { self.completion = completion }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
        func imagePickerController(_ picker: UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]) { completion(info[.originalImage] as? UIImage) }
    }
}

private struct CollectionSelectionEditor: View {
    @ObservedObject var session: Session
    let membership: String
    let collection: OperationRow
    let done: () -> Void
    @State private var kind = "products"
    @State private var selected = ""
    @State private var quantity = "1"
    @State private var rows: [OperationRow] = []
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        Form {
            if let error { Text(error).foregroundStyle(.red) }
            Picker("Type",selection:$kind) { ForEach(["products","labor","tools","equipment"],id:\.self) { Text($0.capitalized).tag($0) } }
            Picker("Item",selection:$selected) {
                Text("Select inventory").tag("")
                ForEach(rows) { Text($0.title).tag($0.id) }
            }
            TextField("Whole quantity (0 removes selection)",text:$quantity).keyboardType(.numberPad)
            Button("Save selection") { Task {
                guard let item = Int(selected),let q = Int(quantity),q >= 0 else { error = "Select an item and a whole quantity.";return }
                busy = true; defer { busy = false }
                do {
                    _ = try await session.business { api,token in try await api.operation("collections/\(collection.id)/native-selection",token:token,membership:membership,method:"PUT",body:["contentType":kind,"itemId":item,"quantity":q,"expectedUpdatedAt":collection.text("updatedAt")]) }
                    done()
                } catch { self.error = (error as? APIError)?.message ?? "Selection was not confirmed. Reload the collection before retrying." }
            } }.disabled(busy)
        }.workspaceSurface().navigationTitle("Collection items")
         .task(id:kind) {
            selected = ""; rows = []
            do { rows = try await session.business { api,token in try APIClient.operationRows(await api.operation("inventory/\(kind)",token:token,membership:membership)) } }
            catch { self.error = "Inventory could not be loaded. Select the type again to retry." }
         }
    }
}

private struct ProjectInventoryPicker: View {
    let session: Session
    let membership: String
    let path: String
    let add: ([[String: Any]]) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var page = 1
    @State private var rows: [OperationRow] = []
    @State private var quantities: [String: String] = [:]
    @State private var more = false
    @State private var busy = false
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                TextField("Search name or SKU", text: $search)
                    .onChange(of: search) { _, _ in page = 1 }
                if let error { Text(error).foregroundStyle(.red) }
                if loading { ProgressView() }
                if !loading && error == nil && rows.isEmpty { Text("No products with available stock found on this page.") }
                ForEach(rows) { row in
                    VStack(alignment: .leading) {
                        Text(row.title).font(.headline)
                        Text("\(row.text("available")) available").foregroundStyle(.secondary)
                        TextField("Quantity to add", text: Binding(
                            get: { quantities[row.id] ?? "" },
                            set: { quantities[row.id] = $0.isEmpty ? nil : $0 }
                        )).keyboardType(.decimalPad)
                    }
                }
                if page > 1 || more {
                    HStack {
                        Button("Previous") { page -= 1 }.disabled(page == 1 || loading)
                        Spacer()
                        Button("Next") { page += 1 }.disabled(!more || loading)
                    }.buttonStyle(.borderless)
                }
                Button("Add Items") { Task { await save() } }.disabled(quantities.isEmpty || busy)
            }
            .disabled(busy)
            .workspaceSurface()
            .navigationTitle("Add From Inventory")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
            .task(id: "\(page):\(search)") { await load() }
        }.interactiveDismissDisabled(busy)
    }

    private func load() async {
        var url = URLComponents()
        url.path = path
        url.queryItems = [.init(name: "search", value: search), .init(name: "page", value: String(page))]
        loading = true
        error = nil
        do {
            let data = try await session.business { api, token in
                try await api.operation(url.string ?? path, token: token, membership: membership)
            }
            guard !Task.isCancelled else { return }
            rows = try APIClient.operationRows(data).filter { (Double($0.text("available")) ?? 0) > 0 }
            more = (data as? [String: Any])?["hasMore"] as? Bool == true
        } catch {
            guard !Task.isCancelled else { return }
            rows = []
            more = false
            self.error = (error as? APIError)?.message ?? "Could not load inventory."
        }
        loading = false
    }

    private func save() async {
        var lines: [[String: Any]] = []
        for (key, value) in quantities {
            guard let id = Int(key), let quantity = Double(value), quantity.isFinite, quantity > 0,
                  abs(quantity * 100 - (quantity * 100).rounded()) < 0.002 else {
                error = "Enter a positive quantity with up to two decimal places for each product."
                return
            }
            lines.append(["productId": id, "quantity": quantity])
        }
        busy = true
        error = nil
        defer { busy = false }
        do { try await add(lines) }
        catch { self.error = (error as? APIError)?.message ?? error.localizedDescription }
    }
}

private struct NativeCollectionImportPicker: View {
    @ObservedObject var session: Session
    let membership: String
    var productsOnly = false
    let add: ([[String:Any]]) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [OperationRow] = []
    @State private var preview: [[String:Any]]?
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                if busy { ProgressView() }
                if let preview {
                    ForEach(preview.indices,id:\.self) { i in
                        Text("\(preview[i]["name"] as? String ?? "Item") — \(String(describing:preview[i]["quantity"] ?? 0)) × \(String(describing:preview[i]["unitPrice"] ?? 0))")
                    }
                    if productsOnly && preview.isEmpty { Text("This collection has no products to add.") }
                    Button(productsOnly ? "Import Collection" : "Add reviewed lines to draft") {
                        Task {
                            busy = true
                            error = nil
                            defer { busy = false }
                            do { try await add(preview) }
                            catch { self.error = (error as? APIError)?.message ?? error.localizedDescription }
                        }
                    }.disabled(preview.isEmpty || busy)
                    Button("Choose another collection") { self.preview = nil }
                } else {
                    ForEach(rows) { row in
                        Button(row.title) { Task {
                            busy = true; error = nil; defer { busy = false }
                            do {
                                let result = try await session.business { api,token in try await api.operation("collections/\(row.id)/import-preview" + (productsOnly ? "?productsOnly=true" : ""),token:token,membership:membership) }
                                guard let object = result as? [String:Any],let lines = object["lineItems"] as? [[String:Any]] else { throw APIError.invalidResponse }
                                preview = lines
                            } catch { self.error = "Could not price this collection. Review its inventory and retry." }
                        } }.disabled(busy)
                    }
                    Button("Refresh / retry") { Task { await load() } }
                }
            }.workspaceSurface().navigationTitle("Import Collection").task { await load() }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
        }.interactiveDismissDisabled(busy)
    }
    private func load() async {
        busy = true; defer { busy = false }
        do { rows = try await session.business { api,token in try APIClient.operationRows(await api.operation("collections",token:token,membership:membership)) }; error = nil }
        catch { self.error = "Collections could not be loaded. Retry." }
    }
}

private struct WorkOrderManagement: View {
    @ObservedObject var session: Session
    let membership: String
    let order: OperationRow
    let done: () -> Void
    @State private var employees: [OperationRow] = []
    @State private var workers: [OperationRow] = []
    @State private var date = ""
    @State private var timezone = TimeZone.current.identifier
    @State private var reason = ""
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        Form {
            if let error { Text(error).foregroundStyle(.red) }
            if busy { ProgressView() }
            Section("Schedule day for assigned employees") {
                TextField("Date YYYY-MM-DD",text:$date)
                TextField("Timezone",text:$timezone).textInputAutocapitalization(.never)
                TextField("Scheduling reason",text:$reason)
                Button("Save job day") { Task { await command("schedule",body:["version":order.value["version"] ?? 0,"action":"save","reason":reason,"appointment":["scheduledDate":date,"timezone":timezone,"shifts":workers.map { ["assignmentId":$0.id,"scheduledDate":date] }]]) } }
            }
            Section("Assign employee") {
                ForEach(employees) { employee in Button(employee.title) { Task { await command("workers",body:["employeeIds":[Int(employee.id) ?? 0]]) } } }
            }
            Section("Assigned employees and tasks") {
                ForEach(workers) { worker in
                    Text(worker.text("displayName")).font(.headline)
                    ForEach((order.value["tasks"] as? [[String:Any]] ?? []).map { OperationRow(value:$0) }) { task in
                        let assigned = (worker.value["assignedTaskIds"] as? [String] ?? []).contains(task.id)
                        Button("\(assigned ? "Unassign" : "Assign") \(task.title)") {
                            Task { await command("workers/\(worker.id)/tasks",method:"PATCH",body:[assigned ? "removeTaskId" : "addTaskId":task.id]) }
                        }
                    }
                    Button("Remove employee from job",role:.destructive) { Task { await command("workers/\(worker.id)",method:"DELETE") } }
                }
            }
        }.disabled(busy).workspaceSurface().navigationTitle("Job management")
         .toolbar { Button("Done") { done() } }
         .task { await load() }
    }
    private func load() async {
        busy = true; defer { busy = false }
        do {
            let people = try await session.business { api,token in try await api.operation("employees",token:token,membership:membership) }
            guard let groups = people as? [String:Any] else { throw APIError.invalidResponse }
            employees = groups.values.flatMap { $0 as? [[String:Any]] ?? [] }.map { OperationRow(value:$0) }
            let result = try await session.business { api,token in try await api.operation("work-orders/\(order.id)/workers",token:token,membership:membership) }
            workers = try APIClient.operationRows(result)
        } catch { self.error = "Employee access or assignment list could not be loaded. Reopen to retry." }
    }
    private func command(_ action:String,method:String="POST",body:[String:Any]=[:]) async {
        busy = true; defer { busy = false }
        do {
            _ = try await session.business { api,token in try await api.operation("work-orders/\(order.id)/\(action)",token:token,membership:membership,method:method,body:body) }
            done()
        } catch { self.error = (error as? APIError)?.message ?? "Action was not confirmed. Your entries are preserved." }
    }
}

private struct InventoryHierarchyField: View {
    @ObservedObject var session: Session
    let membership: String
    let module: OperationalModule
    let level: String
    let parent: String
    @Binding var selection: String
    @State private var rows: [OperationRow] = []
    @State private var failed = false
    @State private var retry = 0
    var body: some View {
        VStack(alignment:.leading) {
            Picker(level.capitalized,selection:$selection) {
                Text("Unspecified").tag("")
                ForEach(rows) { Text($0.title).tag($0.id) }
            }.disabled(level != "trade" && parent.isEmpty)
            if failed { Button("Retry \(level) list") { retry += 1 } }
        }.task(id:parent+String(retry)) {
            rows = []; failed = false
            guard level == "trade" || !parent.isEmpty else { return }
            let type = module == .products ? "product" : module == .tools ? "tool" : module == .equipment ? "equipment" : "labor"
            do { rows = try await session.business { api,token in try APIClient.operationRows(await api.operation("inventory/categories/hierarchy/\(level)?itemType=\(type)"+(parent.isEmpty ? "" : "&parentId=\(parent)"),token:token,membership:membership)) } }
            catch { failed = true }
        }
    }
}

private struct NativeAICollectionView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: Session
    let membership: String
    var collectionID: Int? = nil
    var collectionName = ""
    @State private var provider = "openai"
    @State private var model = ""
    @State private var key = ""
    @State private var customID = ""
    @State private var newProviderName = ""
    @State private var newProviderEndpoint = ""
    @State private var showAddProvider = false
    @State private var showAddModel = false
    @State private var newModelName = ""
    @State private var prompt = ""
    @State private var recommendedModels: [String: [[String: String]]] = [:]
    @State private var settings: [String:Any] = ["provider":"openai","modelId":"","customProviders":[],"customModels":[]]
    @State private var version = 0
    @State private var settingsSaved = false
    @State private var ready = false
    @State private var settingsLoadError: String?
    @State private var canUseSessionSettings = false
    @State private var collection: [String:Any]?
    @State private var preview: [[String:Any]] = []
    @State private var removed: [(index: Int, item: [String: Any], row: [String: Any])] = []
    @State private var previewExpanded = true
    @State private var requestID = UUID().uuidString.lowercased()
    @State private var busy = false
    @State private var saveUnconfirmed = false
    @State private var message: String?
    private let builtInProviders = ["openai", "anthropic", "google", "deepseek"]
    private var customProviders: [[String:Any]] { settings["customProviders"] as? [[String:Any]] ?? [] }
    private var customModels: [[String:Any]] { settings["customModels"] as? [[String:Any]] ?? [] }
    private var providerID: String { provider == "custom" ? "custom:" + customID : provider }
    private var customEndpoint: String {
        customProviders.first { $0["id"] as? String == customID }?["baseUrl"] as? String ?? ""
    }
    private var savedModels: [[String:Any]] {
        customModels.filter { row in
            row["provider"] as? String == provider && (provider != "custom" || row["customProviderId"] as? String == customID)
        }
    }

    private var modelOptions: [[String:Any]] {
        let savedIDs = Set(savedModels.map(rawModel))
        return (recommendedModels[provider] ?? []).filter { !savedIDs.contains($0["modelId"] ?? "") } + savedModels
    }
    private var editableModel: Binding<String> {
        Binding(get: { model }, set: { model = $0; settingsSaved = false })
    }

    var body: some View {
        Form {
            if let message { Text(message) }
            Text("Uses your provider account and may incur provider charges. The key is kept only on this screen and sent over HTTPS for this request. Review every suggestion before saving.").font(.caption)
            if let settingsLoadError {
                Section {
                    Text(settingsLoadError)
                    if canUseSessionSettings { Text("You can use a provider and model for this session while saving is unavailable.") }
                    Button("Retry loading settings") { Task { await load() } }.disabled(busy)
                }
            } else if !ready {
                ProgressView("Loading saved settings…")
            }
            Section("AI Settings") {
                Picker("Provider", selection: Binding(get: { providerID }, set: selectProvider)) {
                    ForEach(builtInProviders, id: \.self) { Text($0.capitalized).tag($0) }
                    ForEach(customProviders.compactMap { $0["id"] as? String }, id: \.self) { id in
                        Text(customProviders.first { $0["id"] as? String == id }?["label"] as? String ?? id).tag("custom:" + id)
                    }
                }
                if provider == "custom", !customEndpoint.isEmpty {
                    Text("EzBoss forwards your temporary key, prompt, and relevant inventory to the provider.").font(.footnote)
                    Button("Remove Provider", role: .destructive, action: removeProvider)
                }
                if showAddProvider {
                    TextField("Provider name", text: $newProviderName)
                    TextField("HTTPS endpoint", text: $newProviderEndpoint).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Add Provider", action: addProvider)
                } else {
                    Button("Add Provider") { showAddProvider = true }
                }
                if !modelOptions.isEmpty {
                    Picker("Models", selection: editableModel) {
                        if !modelOptions.contains(where: { rawModel($0) == model }) {
                            Text(model.isEmpty ? "Select a model" : model).tag(model)
                        }
                        ForEach(modelOptions.indices, id: \.self) { index in
                            let entry = modelOptions[index]
                            Text(entry["name"] as? String ?? rawModel(entry)).tag(rawModel(entry))
                        }
                    }
                }
                if savedModels.contains(where: { rawModel($0) == model }) {
                    Button("Remove Model", role: .destructive, action: removeModel)
                }
                TextField("Model ID", text: editableModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                if showAddModel {
                    TextField("Model display name", text: $newModelName)
                    Button("Add Model", action: addModel).disabled(model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button("Add Model") { showAddModel = true }
                }
                SecureField("Temporary provider key",text: Binding(get: { key }, set: { key = $0; settingsSaved = false })).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(settingsSaved ? "Saved" : "Save Settings") { Task { await saveSettings() } }
                    .disabled(!ready || settingsSaved)
            }.disabled((!ready && !canUseSessionSettings) || busy)
            if collectionID != nil { Text(collectionName).font(.headline) }
            TextField(collectionID == nil ? "Describe the collection you need" : "Describe what to add", text: $prompt, axis: .vertical)
                .disabled(busy || saveUnconfirmed)
            Button("Generate suggestions") { Task { await generate() } }.disabled(busy || saveUnconfirmed || (!ready && !canUseSessionSettings) || key.isEmpty || model.isEmpty || model.count > 200 || prompt.isEmpty)
            if busy { ProgressView("Waiting for confirmation…") }
            if collection != nil {
                Section {
                    DisclosureGroup(isExpanded: $previewExpanded) {
                        if collectionID == nil {
                            TextField("Name", text: Binding(get: { collection?["name"] as? String ?? "" }, set: { collection?["name"] = $0 })).disabled(busy || saveUnconfirmed)
                            TextField("Description", text: Binding(get: { collection?["description"] as? String ?? "" }, set: { collection?["description"] = $0 }), axis: .vertical)
                                .disabled(busy || saveUnconfirmed)
                        }
                        if preview.isEmpty {
                            Text(collectionID == nil ? "No matching inventory items were selected." : "No new inventory items to add. Try a different prompt.")
                        }
                        ForEach(["Products", "Labor", "Tools", "Equipment"], id: \.self) { label in
                            let indices = preview.indices.filter { preview[$0]["contentType"] as? String == label.lowercased() }
                            if !indices.isEmpty {
                                Text("\(label) (\(indices.count))").font(.caption).foregroundStyle(.secondary)
                                ForEach(indices, id: \.self) { index in
                                    HStack {
                                        Text("\(preview[index]["name"] as? String ?? "Inventory") × \(String(describing: preview[index]["quantity"] ?? 0))")
                                        Spacer()
                                        Button("Remove", role: .destructive) { removeSuggestion(at: index) }
                                            .buttonStyle(.borderless).disabled(busy || saveUnconfirmed)
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("Collection Preview").font(.caption)
                                Text(collectionID == nil ? collection?["name"] as? String ?? "" : collectionName).font(.headline)
                            }
                            Spacer()
                            Text("\(preview.count) \(preview.count == 1 ? "item" : "items")").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !removed.isEmpty {
                        Button("Undo removal", action: undoRemoval).disabled(busy || saveUnconfirmed)
                    }
                    Button(collectionID == nil
                           ? (saveUnconfirmed ? "Retry saving collection" : "Save reviewed collection")
                           : (saveUnconfirmed ? "Retry adding items" : "Add to Collection")) {
                        Task { await save() }
                    }.disabled(busy || (collectionID != nil ? preview.isEmpty : (collection?["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
        }.workspaceSurface().navigationTitle(collectionID == nil ? "AI collections" : "Add items with AI")
         .interactiveDismissDisabled(busy)
         .toolbar {
             if collectionID != nil {
                 ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(busy) }
             }
         }
         .task { await load() }

    }
    private func load() async {
        settingsLoadError = nil
        canUseSessionSettings = false
        do {
            let result = try await session.business { api,token in try await api.operation("collection-ai-settings",token:token,membership:membership) }
            guard let record = result as? [String:Any], let loadedVersion = record["version"] as? Int else { throw APIError.invalidResponse }
            version = loadedVersion
            recommendedModels = record["models"] as? [String: [[String: String]]] ?? [:]
            if let stored = record["settings"] as? [String:Any] {
                settings = stored
                let selected = stored["provider"] as? String ?? "openai"
                let custom = stored["activeCustomProviderId"] as? String ?? ""
                let id = selected == "custom" ? "custom:" + custom : selected
                selectProvider(id, modelID: stored["modelId"] as? String ?? "")
            } else {
                model = recommendedModels[provider]?.first?["modelId"] ?? ""
            }
            ready = true
        } catch {
            if let authorizationError = error as? APIError, authorizationError.requiresSignIn {
                settingsLoadError = authorizationError.message
            } else {
                settingsLoadError = "Could not load saved AI settings."
                canUseSessionSettings = true
            }
        }
    }
    private func stripModelPrefix(_ id: String) -> String {
        let prefix = providerID + ":"
        return id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : id
    }

    private func rawModel(_ entry: [String:Any]) -> String {
        entry["modelId"] as? String ?? stripModelPrefix(entry["id"] as? String ?? "")
    }

    private func selectProvider(_ id: String) { selectProvider(id, modelID: nil) }

    private func selectProvider(_ id: String, modelID: String?) {
        var selections = settings["modelIdsByProvider"] as? [String:String] ?? [:]
        if modelID == nil {
            selections[providerID] = model.isEmpty ? "" : providerID + ":" + model
            settings["modelIdsByProvider"] = selections
        }
        settingsSaved = false
        provider = id.hasPrefix("custom:") ? "custom" : id
        customID = provider == "custom" ? String(id.dropFirst(7)) : ""
        model = stripModelPrefix(modelID ?? selections[id] ?? recommendedModels[provider]?.first?["modelId"] ?? "")
        key = ""
        showAddModel = false
        newModelName = ""
    }

    private func addProvider() {
        let name = newProviderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = newProviderEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200, endpoint.count <= 2000, customProviders.count < 50,
              let url = URLComponents(string: endpoint), url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.port == nil || url.port == 443, url.query == nil, url.fragment == nil else {
            message = "Enter a provider name and an HTTPS URL on port 443 without credentials, a query, or a fragment."
            return
        }
        let id = UUID().uuidString.lowercased()
        settings["customProviders"] = customProviders + [["id": id, "label": name, "baseUrl": endpoint]]
        selectProvider("custom:" + id)
        newProviderName = ""; newProviderEndpoint = ""; showAddProvider = false
        message = nil
    }

    private func removeProvider() {
        let removedID = providerID
        settings["customProviders"] = customProviders.filter { $0["id"] as? String != customID }
        settings["customModels"] = customModels.filter { $0["customProviderId"] as? String != customID }
        selectProvider("openai")
        var selections = settings["modelIdsByProvider"] as? [String:String] ?? [:]
        selections.removeValue(forKey: removedID)
        settings["modelIdsByProvider"] = selections
    }

    private func removeModel() {
        settingsSaved = false
        let removed = model
        settings["customModels"] = customModels.filter { entry in
            !savedModels.contains { $0["id"] as? String == entry["id"] as? String && rawModel($0) == removed }
        }
        model = ""
    }

    private func addModel() {
        let raw = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = newModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.count <= 200, providerID.count + raw.count < 300, name.count <= 300, customModels.count < 500,
              !savedModels.contains(where: { rawModel($0) == raw }) else {
            message = "Enter a unique model ID of up to 200 characters and a display name of up to 300 characters."
            return
        }
        var entry: [String:Any] = ["id": providerID + ":" + raw, "modelId": raw, "name": name.isEmpty ? raw : name,
                                  "provider": provider, "contextWindow": 0, "source": "manual"]
        if provider == "custom" { entry["customProviderId"] = customID }
        settingsSaved = false
        settings["customModels"] = customModels + [entry]
        model = raw; newModelName = ""; showAddModel = false
        message = nil
    }

    private func saveSettings() async {
        let raw = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.count <= 200, providerID.count + raw.count < 300 else { message = "The model ID is too long."; return }
        busy = true; defer { busy = false }
        let modelID = raw.isEmpty ? "" : providerID + ":" + raw
        var updated = settings
        updated["provider"] = provider
        updated["modelId"] = modelID
        updated["activeCustomProviderId"] = provider == "custom" ? customID : nil
        var selections = updated["modelIdsByProvider"] as? [String:String] ?? [:]
        selections[providerID] = modelID
        updated["modelIdsByProvider"] = selections
        do {
            let result = try await session.business { api,token in
                try await api.operation("collection-ai-settings", token: token, membership: membership, method: "PUT",
                                        body: ["version": version, "settings": updated])
            }
            guard let nextVersion = (result as? [String:Any])?["version"] as? Int else { throw APIError.invalidResponse }
            version = nextVersion
            settings = updated
            model = raw
            settingsSaved = true
            message = "AI settings saved."
        } catch { message = "Settings could not be saved. Reopen AI collections if they changed elsewhere." }
    }
    private func removeSuggestion(at index: Int) {
        guard var items = collection?["items"] as? [[String: Any]], items.indices.contains(index) else { return }
        removed.append((index, items.remove(at: index), preview.remove(at: index)))
        collection?["items"] = items
        requestID = UUID().uuidString.lowercased()
    }

    private func undoRemoval() {
        guard var items = collection?["items"] as? [[String: Any]], let last = removed.popLast() else { return }
        items.insert(last.item, at: last.index)
        preview.insert(last.row, at: last.index)
        collection?["items"] = items
    }

    private func generate() async {
        busy = true; message = nil; defer { busy = false }
        do {
            var body: [String: Any] = ["provider": provider, "model": model, "prompt": prompt]
            if provider == "custom" { body["baseUrl"] = customEndpoint }
            if let collectionID { body["collectionId"] = collectionID }
            let result = try await session.business { api, token in
                try await api.operation("native-collection-ai/generate", token: token, membership: membership, method: "POST", body: body, providerKey: key)
            }
            guard let object = result as? [String:Any],let proposal = object["collection"] as? [String:Any],let rows = object["preview"] as? [[String:Any]] else { throw APIError.invalidResponse }
            collection = proposal; preview = rows; removed = []; previewExpanded = true; requestID = UUID().uuidString.lowercased()
        } catch { message = "Generation did not complete. Your prompt and previous review are preserved. Check provider/model and retry." }
    }
    private func save() async {
        guard let collection, !busy else { return }
        busy = true; defer { busy = false }
        if let collectionID {
            guard let items = collection["items"] as? [[String: Any]], !items.isEmpty else { return }
            saveUnconfirmed = true
            do {
                _ = try await session.business { api, token in
                    try await api.operation("native-collection-ai/append", token: token, membership: membership, method: "POST",
                                            body: ["requestId": requestID, "collectionId": collectionID, "items": items])
                }
                dismiss()
            } catch APIError.conflict {
                saveUnconfirmed = false
                message = "The additions could not be saved. Generate fresh suggestions and try again."
            } catch {
                message = "Save was not confirmed. Retry adding the same items."
            }
            return
        }
        saveUnconfirmed = true
        do {
            _ = try await session.business { api,token in try await api.operation("native-collection-ai/save",token:token,membership:membership,method:"POST",body:["requestId":requestID,"collection":collection]) }
            self.collection = nil; preview = []; removed = []; saveUnconfirmed = false; message = "Collection saved. Open Collections to edit quantities or import it into a draft."
        } catch { message = "Save was not confirmed. Your review is preserved; retry uses the same save request." }
    }
}


private struct NativePeopleSettings: View {
    @ObservedObject var session: Session
    let membership: String
    let settings: Bool
    @State private var path = "clients"
    @State private var employeeProfile = false
    @State private var rows: [OperationRow] = []
    @State private var editing: OperationRow?
    @State private var values: [String:String] = [:]
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?
    @State private var search = ""
    private var endpoint: String { settings ? (employeeProfile ? "account/employee-profile" : "profile") : path }
    private var fields: [String] {
        if settings && employeeProfile { return ["name","phoneMobile","phoneOther","address","address2","city","state","zipCode","emergencyContactName","emergencyContactPhone"] }
        if settings { return ["firstName","lastName","phone","company","companyAddress","currency","timezone"] }
        if path == "employees" { return ["name","email","phoneMobile","employeeRole","hireDate","address","city","state","zipCode","emergencyContactName","emergencyContactPhone","notes"] }
        return ["name","email","phoneMobile","companyName","billingAddress","billingCity","billingState","billingZipCode","notes"]
    }
    var body: some View {
        Form {
            WorkspaceHeader(title: settings ? "Settings" : "People", subtitle: settings ? "Profile and company preferences" : "Clients, employees and invitations")
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if settings { Toggle("My employee profile",isOn:$employeeProfile).disabled(busy) }
            if !settings { Picker("People",selection:$path) { Text("Clients").tag("clients"); Text("Employees").tag("employees") }.disabled(busy) }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if let message { Text(message) }
            if let row = editing {
                ForEach(fields,id: \.self) { key in
                    TextField(key.replacingOccurrences(of: "([a-z])([A-Z])",with:"$1 $2",options:.regularExpression).capitalized,text:Binding(get:{values[key] ?? ""},set:{values[key]=$0})).disabled(busy)
                }
                if path == "employees" && !settings && !row.id.isEmpty {
                    let active = row.value["isActive"] as? Bool ?? true
                    Text(active ? "Account access: Active" : "Account access: Suspended")
                    Button(active ? "Suspend employee" : "Reactivate employee") { Task { await saveAccess(row,!active) } }.disabled(busy)
                }
                Button("Save") { Task { await save(row) } }.disabled(busy)
                Button("Discard / reload") { Task { await load() } }.disabled(busy)
            } else {
                Button("Refresh / retry") { Task { await load() } }.disabled(busy)
                if !settings {
                    Button(path == "clients" ? "Create client" : "Create employee") { editing=OperationRow(value:[:]);values=[:];message=nil }.disabled(busy)
                    TextField("Search",text:$search)
                    ForEach(rows.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { row in
                        Button(row.title) { editing=row;values=Dictionary(uniqueKeysWithValues:fields.map{($0,row.text($0))});message=nil }
                    }
                    if rows.isEmpty && !busy && error == nil { Text("No people in this company.") }
                }
            }
        }.workspaceSurface().navigationTitle(settings ? "Profile and preferences" : "People").task(id:endpoint) { await load() }
    }
    private func load() async {
        busy=true;error=nil;rows=[];editing=nil
        defer {busy=false}
        do {
            let result=try await session.business { api,token in try await api.operation(endpoint,token:token,membership:membership) }
            guard let object=result as? [String:Any] else { throw APIError.invalidResponse }
            if settings { let row=OperationRow(value:employeeProfile ? object["profile"] as? [String:Any] ?? [:] : object);editing=row;values=Dictionary(uniqueKeysWithValues:fields.map{($0,row.text($0))}) }
            else { rows=object.values.compactMap{$0 as? [[String:Any]]}.flatMap{$0}.map{OperationRow(value:$0)}.sorted{$0.title<$1.title} }
        } catch { self.error=(error as? APIError)?.message ?? "Could not load. Retry." }
    }
    private func save(_ row: OperationRow) async {
        busy=true;error=nil;message=nil
        do {
            let changed=fields.filter{row.id.isEmpty || values[$0,default:""] != row.text($0)}
            let body=Dictionary(uniqueKeysWithValues:changed.map{($0,values[$0,default:""] as Any)})
            _=try await session.business { api,token in try await api.operation(endpoint + (!settings && !row.id.isEmpty ? "/"+row.id : ""),token:token,membership:membership,method:settings || !row.id.isEmpty ? "PATCH":"POST",body:body) }
            message="Saved";await load()
        } catch { self.error=(error as? APIError)?.message ?? "Save was not confirmed. Check before retrying." }
        busy=false
    }
    private func saveAccess(_ row: OperationRow,_ active: Bool) async {
        busy=true;error=nil
        do {
            _=try await session.business { api,token in try await api.operation("employees/"+row.id,token:token,membership:membership,method:"PATCH",body:["isActive":active]) }
            message="Account access updated";await load()
        } catch { self.error=(error as? APIError)?.message ?? "Change was not confirmed. Retry." }
        busy=false
    }
}


private struct NativeAccountLifecycle: View {
    @ObservedObject var session: Session
    let membership: String
    @State private var data: [String:Any] = [:]
    @State private var confirmation = ""
    @State private var requestID = UUID().uuidString.lowercased()
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        Form {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            Button("Refresh / retry") { Task { await load() } }.disabled(busy)
            Section("Terms") {
                if let document=data["document"] as? [String:Any],let version=document["version"] as? String,let hash=document["sha256"] as? String {
                    Text("Version: \(version)")
                    if let address=document["url"] as? String,let url=URL(string:address),url.scheme == "https" { Link("Read terms",destination:url) }
                    if document["accepted"] as? Bool == true { Text("Accepted") }
                    else { Button("I have read and accept these terms") { Task { await action("account/terms-acceptance",["version":version,"sha256":hash,"accepted":true]) } }.disabled(busy) }
                } else { Text("Reviewed terms have not been published yet.") }
            }
            Section("Account deletion request") {
                Text(data["notice"] as? String ?? "Loading account request information…")
                ForEach((data["requests"] as? [[String:Any]] ?? []).map{OperationRow(value:$0)}) { row in
                    Text(row.text("status"));Text(row.text("createdAt"));Text(row.text("reviewMessage"))
                    if ["requested","under_review","action_required"].contains(row.text("status")),let version=row.value["version"] as? Int {
                        Button("Cancel request",role:.destructive) { Task { await action("account/deletion-requests/"+row.id+"/cancel",["version":version]) } }.disabled(busy)
                    }
                }
                TextField("Type REQUEST DELETION",text:$confirmation).textInputAutocapitalization(.characters)
                Button("Submit for review",role:.destructive) { Task { await action("account/deletion-requests",["requestId":requestID,"confirmation":confirmation]) } }.disabled(busy || confirmation != "REQUEST DELETION" || data.isEmpty)
            }
        }.workspaceSurface().navigationTitle("Account requests").task { await load() }
    }
    private func load() async {
        busy=true;error=nil;defer{busy=false}
        do { data=try await session.business { api,token in try await api.operation("account/lifecycle",token:token,membership:membership) } as? [String:Any] ?? [:] }
        catch { data=[:];self.error=(error as? APIError)?.message ?? "Unable to load. Retry." }
    }
    private func action(_ path: String,_ body: [String:Any]) async {
        busy=true;error=nil
        do {
            _=try await session.business { api,token in try await api.operation(path,token:token,membership:membership,method:"POST",body:body) }
            confirmation="";requestID=UUID().uuidString.lowercased();await load()
        } catch { self.error=(error as? APIError)?.message ?? "Request was not confirmed. Refresh status before retrying." }
        busy=false
    }
}


private struct NativeBusinessRecords: View {
    @ObservedObject var session: Session
    let membership: String
    let project: Bool
    let canWriteProjects: Bool
    let canDeleteProjects: Bool
    let canWriteProjectDocuments: Bool
    var canDeleteProjectDocuments = false
    var initialProjectID: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var creationStep = 0
    @State private var estimateSearch = ""
    @State private var estimateOptions: [OperationRow] = []
    @State private var workerOptions: [OperationRow] = []
    @State private var selectedEstimates: [String] = []
    @State private var selectedWorkers: Set<String> = []
    @State private var additionalLocations: [[String: String]] = []
    @State private var creationRequestID = UUID()
    @State private var showArchived = false
    @State private var appliedArchive = false
    @State private var confirmDelete = false
    @State private var search = ""
    @State private var filter = "all"
    @State private var page = 1
    @State private var hasMore = false
    @State private var detailID: String?
    @State private var detail: OperationRow?
    private let statuses = ["planning", "active", "on-hold", "completed", "invoiced", "cancelled"]
    @State private var rows: [OperationRow] = []
    @State private var clients: [OperationRow] = []
    @State private var selected: OperationRow?
    @State private var values: [String:String] = [:]
    @State private var clientID = ""
    @State private var status = "planning"
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?
    private var path: String { project ? "projects" : "finance-records" }
    private var projectKeys: [String] { ["name","projectType","startDate","estimatedEndDate","actualEndDate","description","notes"] }
    private var addressKeys: [String] { ["address","address2","city","state","zipCode"] }
    private var financeKeys: [String] { ["date","estimate","poNumber","invoice","invoiceValue","payment","paymentMethod","paymentDate","serviceAddress","jobCompletionDate","completedFor","agent"] }
    private var fields: [String] { project ? projectKeys + addressKeys + ["completionPercentage", "tags"] : financeKeys }

    private func editorField(_ key: String, label customLabel: String? = nil) -> some View {
        let label = key == "tags" ? "Tags (one per line)" : key.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).capitalized
        return TextField(customLabel ?? label, text: Binding(get: { values[key, default: ""] }, set: { values[key] = $0 }),
                         axis: ["tags", "description"].contains(key) ? .vertical : .horizontal).disabled(busy)
    }

    private var estimateClientID: String? {
        estimateOptions.first { $0.id == selectedEstimates.first }?.text("clientId")
    }

    private var locationLabels: [String: String] {
        ["address": "Street address", "address2": "Apt or suite (optional)", "city": "City", "state": "State", "zipCode": "ZIP code"]
    }

    private func showLocations(skipEstimates: Bool) {
        error = nil
        if skipEstimates { selectedEstimates = [] }
        if let id = estimateClientID, clientID != id {
            selectClient(id, forNewProject: true)
            if let estimate = estimateOptions.first(where: { $0.id == selectedEstimates.first }),
               let location = estimate.value["location"] as? [String: Any],
               let street = location["address"] as? String, !street.isEmpty {
                for key in addressKeys { values[key] = location[key] as? String ?? "" }
            }
        }
        creationStep = 1
    }

    private var projectDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    @ViewBuilder private func projectDateField(_ key: String, label: String) -> some View {
        let formatter = projectDateFormatter
        if let date = formatter.date(from: values[key, default: ""]) {
            DatePicker(label, selection: Binding(
                get: { formatter.date(from: values[key, default: ""]) ?? date },
                set: { values[key] = formatter.string(from: $0) }
            ), displayedComponents: .date)
        } else {
            Button("Set \(label.lowercased())") {
                let defaultDate = key == "estimatedEndDate" ? formatter.date(from: values["startDate", default: ""]) ?? .now : .now
                values[key] = formatter.string(from: defaultDate)
            }
        }
    }

    @ViewBuilder private func newProjectSteps(_ row: OperationRow) -> some View {
        Text("Step \(creationStep + 1) of 3").foregroundStyle(.secondary)
        switch creationStep {
        case 0:
            Section("Add existing estimates") {
                TextField("Search estimates", text: $estimateSearch)
                Text("\(selectedEstimates.count) selected · Select estimates for the same client.")
                    .font(.footnote).foregroundStyle(.secondary)
                let search = estimateSearch.trimmingCharacters(in: .whitespacesAndNewlines)
                let matches = estimateOptions.filter {
                    search.isEmpty || "\($0.text("estimateNumber")) \($0.text("clientName"))".localizedCaseInsensitiveContains(search)
                }
                if matches.isEmpty { Text(search.isEmpty ? "No available estimates." : "No matching estimates.") }
                ForEach(matches) { estimate in
                    let checked = selectedEstimates.contains(estimate.id)
                    Button {
                        if checked { selectedEstimates.removeAll { $0 == estimate.id } }
                        else { selectedEstimates.append(estimate.id) }
                    } label: {
                        Label("\(estimate.text("estimateNumber")) · \(estimate.text("clientName"))",
                              systemImage: checked ? "checkmark.square.fill" : "square")
                    }
                    .accessibilityAddTraits(checked ? .isSelected : [])
                    .disabled(estimateClientID.map { $0 != estimate.text("clientId") } ?? false)
                }
                Button("Refresh estimates") { Task { await loadCreationOptions() } }
                Button("No existing estimates") { showLocations(skipEstimates: true) }
                Button("Continue") { showLocations(skipEstimates: false) }
                    .disabled(selectedEstimates.isEmpty)
            }
        case 1:
            Section("Add workers and locations") {
                Text("Who's working and where?").foregroundStyle(.secondary)
                Text("Workers (optional)").font(.headline)
                if workerOptions.isEmpty { Text("No active workers available.") }
                ForEach(workerOptions) { worker in
                    Toggle(worker.title, isOn: Binding(
                        get: { selectedWorkers.contains(worker.id) },
                        set: { checked in
                            if checked { selectedWorkers.insert(worker.id) }
                            else { selectedWorkers.remove(worker.id) }
                        }
                    ))
                }
                Picker("Client", selection: Binding(get: { clientID }, set: { selectClient($0, forNewProject: true) })) {
                    Text("Select a client").tag("")
                    ForEach(clients) { Text($0.title).tag($0.id) }
                }.disabled(estimateClientID != nil)
            }
            Section("Primary location") {
                ForEach(addressKeys, id: \.self) { key in
                    TextField(locationLabels[key] ?? key, text: Binding(
                        get: { values[key, default: ""] }, set: { values[key] = $0 }
                    ))
                }
            }
            ForEach(additionalLocations.indices, id: \.self) { index in
                Section("Additional location \(index + 1)") {
                    ForEach(addressKeys, id: \.self) { key in
                        TextField(locationLabels[key] ?? key, text: Binding(
                            get: { additionalLocations.indices.contains(index) ? additionalLocations[index][key, default: ""] : "" },
                            set: { if additionalLocations.indices.contains(index) { additionalLocations[index][key] = $0 } }
                        ))
                    }
                    Button("Remove location", role: .destructive) { additionalLocations.remove(at: index) }
                }
            }
            Section {
                Button("Add another location") { additionalLocations.append([:]) }
                    .disabled(additionalLocations.count >= 25)
                Button("Back") { error = nil; creationStep = 0 }
                Button("Continue") {
                    let required = addressKeys.filter { $0 != "address2" }
                    guard !clientID.isEmpty, ([values] + additionalLocations).allSatisfy({ location in
                        required.allSatisfy { !location[$0, default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    }) else {
                        error = "Select a client and complete each location."
                        return
                    }
                    error = nil
                    creationStep = 2
                }
            }
        default:
            Section("Project details") {
                editorField("name", label: "Project name")
                projectDateField("startDate", label: "Start date")
                projectDateField("estimatedEndDate", label: "Estimated end date")
                editorField("budget", label: "Budget (optional)").keyboardType(.decimalPad)
                editorField("description", label: "Description (optional)")
            }
            Section {
                Button("Back") { error = nil; creationStep = 1 }
                Button("Create project") { Task { await save(row) } }
                    .buttonStyle(.borderedProminent).tint(WorkspaceDesign.primary)
            }
        }
    }

    var body: some View {
        Form {
            if project, let row = selected {
                if row.id.isEmpty {
                    Button {
                        selected = nil
                        error = nil
                    } label: {
                        Label("Back to Projects", systemImage: "arrow.left")
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy)
                    .listRowBackground(Color.clear)
                }
                Text(row.id.isEmpty ? "Create New Project" : "Edit Project")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
            } else if detailID == nil {
                WorkspaceHeader(title: project ? "Projects" : "Finances", subtitle: project ? "Projects, clients and progress" : "Records and linked payment summaries")
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if let message { Text(message) }
            if let row = selected {
                if project && row.id.isEmpty {
                    newProjectSteps(row).disabled(busy)
                } else if project {
                    Section("General") {
                        editorField("name")
                        editorField("projectType")
                        Picker("Client", selection: Binding(get: { clientID }, set: { selectClient($0, forNewProject: row.id.isEmpty) })) {
                            Text("Select client").tag("")
                            ForEach(clients) { Text($0.title).tag($0.id) }
                        }.disabled(busy)
                        Picker("Status", selection: $status) {
                            ForEach(statuses, id: \.self) { Text($0).tag($0) }
                        }.disabled(busy)
                        editorField("description")
                    }
                    Section("Service address") {
                        ForEach(addressKeys, id: \.self) { editorField($0) }
                    }
                    Section("Schedule") {
                        ForEach(["startDate", "estimatedEndDate", "actualEndDate"], id: \.self) { editorField($0) }
                    }
                    Section("Progress and notes") {
                        ForEach(["completionPercentage", "notes", "tags"], id: \.self) { editorField($0) }
                    }
                    Section {
                        Button(row.id.isEmpty ? "Create Project" : "Save Changes") { Task { await save(row) } }
                            .buttonStyle(.borderedProminent).tint(WorkspaceDesign.primary).disabled(busy)
                        Button("Cancel") { Task { await load() } }.disabled(busy)
                    }
                } else {
                    if let summary=row.value["paymentSummary"] as? [String:Any] { Text("Ledger: \(summary["paid"] ?? "") / \(summary["total"] ?? "") · \(summary["status"] ?? "")") }
                    Text("Manual record fields do not alter the invoice payment ledger. Record payments or refunds on the document.")
                    ForEach(financeKeys, id: \.self) { editorField($0) }
                    Button("Save") { Task { await save(row) } }.disabled(busy)
                    Button("Discard / reload") { Task { await load() } }.disabled(busy)
                }
            } else if let id = detailID {
                if initialProjectID == nil {
                    Button("Back to projects") { detailID = nil; detail = nil; Task { await load() } }.disabled(busy)
                }
                if let detail {
                    let archived = !detail.text("archivedAt").isEmpty
                    WorkspaceHeader(
                        title: detail.title,
                        subtitle: [detail.text("projectNumber"), detail.text("clientName")]
                            .filter { !$0.isEmpty }.joined(separator: " · ")
                    )
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    Section {
                        if canWriteProjects && !archived {
                            Button("Edit") { Task { await openEditor(detail) } }.disabled(busy)
                        }
                        if canWriteProjects {
                            Button(archived ? "Restore" : "Archive") {
                                Task { await changeLifecycle(detail, archived: !archived) }
                            }.disabled(busy)
                        }
                        if canDeleteProjects {
                            Button("Delete", role: .destructive) { confirmDelete = true }.disabled(busy)
                        }
                    }
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                VStack(spacing: 6) {
                                    Text("Overview").fontWeight(.semibold)
                                    Rectangle().frame(height: 2)
                                }
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(WorkspaceDesign.primary)
                                .accessibilityAddTraits(.isSelected)
                                NavigationLink("Documents") {
                                    ProjectDocuments(session: session, membership: membership, project: detail, canCreate: canWriteProjectDocuments && !archived,
                                                     canWriteEstimates: canWriteProjectDocuments, canDelete: canDeleteProjectDocuments)
                                }
                                NavigationLink("Documentation") {
                                    ProjectDocumentation(session: session, membership: membership, projectID: id, canUpload: canWriteProjects && !archived)
                                }
                                NavigationLink("Work orders") {
                                    OperationalBrowser(session: session, membership: membership, module: .workOrders, projectID: id)
                                }
                                NavigationLink("Team") {
                                    ProjectTeam(session: session, membership: membership, projectID: id, canAdd: canWriteProjects && !archived)
                                }
                                NavigationLink("Inventory & Purchasing") {
                                    ProjectInventoryPurchasing(session: session, membership: membership, projectID: id, archived: archived)
                                }
                                NavigationLink("Shipping & Receiving") {
                                    ProjectInventoryPurchasing(session: session, membership: membership, projectID: id, archived: archived, tab: .shipping)
                                }
                                NavigationLink("Punch-list") {
                                    ProjectUpdateNotes(session: session, membership: membership,
                                                       path: "projects/\(id)/punch-list/notes", title: "Punch-list",
                                                       canAdd: canWriteProjects && !archived, punchList: true, projectID: id)
                                }
                                NavigationLink("Financials") {
                                    ProjectFinancials(session: session, membership: membership, projectID: id)
                                }
                                NavigationLink("Inspections") {
                                    ProjectInspections(session: session, membership: membership, projectID: id, canAdd: canWriteProjects && !archived)
                                }
                            }
                            .font(.subheadline)
                            .buttonStyle(.plain)
                        }
                    }
                    Section {
                        if !detail.text("projectType").isEmpty {
                            LabeledContent("Type", value: detail.text("projectType"))
                        }
                        LabeledContent("Status", value: detail.text("status").replacingOccurrences(of: "-", with: " ").capitalized)
                        if archived { Text("Archived").foregroundStyle(.secondary) }
                    }
                    Section("Project Details") {
                        LabeledContent("Start", value: detail.text("startDate"))
                        LabeledContent("Estimated end", value: detail.text("estimatedEndDate"))
                        if !detail.text("actualEndDate").isEmpty { LabeledContent("Actual end", value: detail.text("actualEndDate")) }
                        if let tags = detail.value["tags"] as? [String], !tags.isEmpty {
                            LabeledContent("Tags", value: tags.joined(separator: ", "))
                        }
                        LabeledContent("Progress", value: detail.text("completionPercentage") + "%")
                        if let budget = detail.value["currentBudget"] as? Double {
                            LabeledContent("Budget", value: budget.formatted(.currency(code: "USD")))
                        }
                        if let cost = detail.value["actualCost"] as? Double {
                            LabeledContent("Spent", value: cost.formatted(.currency(code: "USD")))
                        }
                        if let address = detail.value["serviceAddress"] as? [String: Any] {
                            LabeledContent("Primary location", value: addressKeys.map { OperationRow(value: address).text($0) }.filter { !$0.isEmpty }.joined(separator: ", "))
                        }
                        if let sites = detail.value["additionalLocations"] as? [[String: Any]] {
                            ForEach(sites.indices, id: \.self) { index in
                                let site = OperationRow(value: sites[index])
                                LabeledContent("Additional location \(index + 1)", value: addressKeys.map { site.text($0) }.filter { !$0.isEmpty }.joined(separator: ", "))
                            }
                        }
                        if let workers = detail.value["workers"] as? [[String: Any]], !workers.isEmpty {
                            LabeledContent("Workers", value: workers.compactMap { $0["name"] as? String }.joined(separator: ", "))
                        }
                        if !detail.text("description").isEmpty { Text(detail.text("description")) }
                        if !detail.text("notes").isEmpty { Text(detail.text("notes")) }
                    }
                    if error != nil { Button("Reload project") { Task { await openDetail(id) } }.disabled(busy) }
                } else if !busy {
                    Button("Retry") { Task { await openDetail(id) } }
                }
            } else if project {
                Section("Find projects") {
                    TextField("Search by name, number, or client", text: $search)
                    Picker("Project status", selection: $filter) {
                        Text("All statuses").tag("all")
                        ForEach(statuses, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Archived projects", isOn: $showArchived)
                    Button("Apply filters") {
                        appliedSearch = search
                        appliedFilter = filter
                        appliedArchive = showArchived
                        Task { await load(page: 1) }
                    }.disabled(busy || search.utf16.count > 500)
                }
                Button("Refresh / retry") { Task { await load() } }.disabled(busy)
                if canWriteProjects {
                    Button("Create project") { Task { await startCreation() } }.disabled(busy)
                }
                ForEach(rows) { row in
                    Button { Task { await openDetail(row.id) } } label: {
                        VStack(alignment: .leading) {
                            Text(row.title)
                            Text("\(row.text("projectNumber")) · \(row.text("clientName")) · \(row.text("status"))").font(.caption)
                        }
                    }.disabled(busy)
                }
                if rows.isEmpty && !busy && error == nil { Text("No projects found.") }
                if page > 1 || hasMore {
                    HStack {
                        Button("Previous") { Task { await load(page: page - 1) } }.disabled(busy || page == 1)
                        Spacer()
                        Text("Page \(page)")
                        Spacer()
                        Button("Next") { Task { await load(page: page + 1) } }.disabled(busy || !hasMore)
                    }.buttonStyle(.borderless)
                }
            } else {
                Button("Refresh / retry") { Task { await load() } }.disabled(busy)
                Button("Create manual record") { edit(OperationRow(value: ["id": UUID().uuidString.lowercased(), "data": [:]])) }.disabled(busy)
                ForEach(rows) { row in Button((row.value["data"] as? [String: Any])?["invoice"] as? String ?? row.id) { edit(row) } }
                if rows.isEmpty && !busy && error == nil { Text("No records in this company.") }
            }
        }.workspaceSurface().navigationTitle(project ? "Projects" : "Finance").task {
            if let initialProjectID {
                await openDetail(initialProjectID)
            } else {
                await load()
            }
        }
            .confirmationDialog("Permanently delete this project?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete project", role: .destructive) {
                    if let detail { Task { await changeLifecycle(detail, archived: nil) } }
                }
            }
    }
    private func selectClient(_ id: String, forNewProject: Bool) {
        clientID = id
        guard forNewProject else { return }
        let client = clients.first { $0.id == id }
        if let location = client?.value["location"] as? [String: Any] {
            for key in addressKeys { values[key] = location[key] as? String ?? "" }
            return
        }
        let prefix = (client?.value["billingEqualToService"] as? Bool == false) ? "service" : "billing"
        let clientKeys = ["Address", "Address2", "City", "State", "ZipCode"]
        for (field, suffix) in zip(addressKeys, clientKeys) { values[field] = client?.text(prefix + suffix) ?? "" }
    }
    private func edit(_ row: OperationRow) {
        if project && row.id.isEmpty { creationRequestID = UUID() }
        selected=row;message=nil;clientID=row.text("clientId");status=row.text("status").isEmpty ? "planning" : row.text("status")
        let data=project ? row.value : row.value["data"] as? [String:Any] ?? [:]
        let address=row.value["serviceAddress"] as? [String:Any] ?? [:]
        values=Dictionary(uniqueKeysWithValues:fields.map{key in (key,OperationRow(value:project && addressKeys.contains(key) ? address : data).text(key))})
        if project {
            values["tags"] = (row.value["tags"] as? [String] ?? []).joined(separator: "\n")
            if row.id.isEmpty { values["completionPercentage"] = "0" }
        }
    }
    @State private var appliedSearch = ""
    @State private var appliedFilter = "all"

    private func load(page requestedPage: Int? = nil) async {
        selected = nil
        if let detailID { await openDetail(detailID); return }
        busy = true; error = nil; rows = []
        defer { busy = false }
        do {
            var target = path
            if project {
                page = requestedPage ?? page
                var url = URLComponents()
                url.path = "projects/list"
                url.queryItems = [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "search", value: appliedSearch)]
                if appliedFilter != "all" { url.queryItems?.append(URLQueryItem(name: "status", value: appliedFilter)) }
                if appliedArchive { url.queryItems?.append(URLQueryItem(name: "archived", value: "true")) }
                target = url.string ?? "projects/list"
            }
            let result = try await session.business { api, token in
                try await api.operation(target, token: token, membership: membership)
            }
            rows = try APIClient.operationRows(result)
            if project {
                let payload = result as? [String: Any]
                hasMore = payload?["hasMore"] as? Bool == true
            }
        } catch is CancellationError {
            return
        } catch {
            hasMore = false
            self.error = (error as? APIError)?.message ?? "Unable to load. Retry."
        }
    }

    private func openDetail(_ id: String) async {
        detailID = id; detail = nil; error = nil; busy = true
        defer { busy = false }
        do {
            let result = try await session.business { api, token in
                try await api.operation("projects/" + id, token: token, membership: membership)
            }
            guard let value = result as? [String: Any] else { throw APIError.invalidResponse }
            detail = OperationRow(value: value)
        } catch is CancellationError {
            return
        } catch {
            self.error = (error as? APIError) == .missingResource
                ? "Project not found in this company."
                : (error as? APIError)?.message ?? "Unable to load the project. Retry."
        }
    }

    private func startCreation() async {
        creationStep = 0
        estimateSearch = ""
        estimateOptions = []
        workerOptions = []
        selectedEstimates = []
        selectedWorkers = []
        additionalLocations = []
        if await loadCreationOptions() { edit(OperationRow(value: [:])) }
    }

    @discardableResult
    private func loadCreationOptions() async -> Bool {
        busy = true; error = nil
        defer { busy = false }
        do {
            let result = try await session.business { api, token in
                try await api.operation("projects/creation-options", token: token, membership: membership)
            }
            guard let options = result as? [String: [[String: Any]]],
                  let clientRows = options["clients"], let workers = options["workers"], let estimates = options["estimates"]
            else { throw APIError.invalidResponse }
            clients = clientRows.map { OperationRow(value: $0) }
            workerOptions = workers.map { OperationRow(value: $0) }
            estimateOptions = estimates.map { OperationRow(value: $0) }
            selectedEstimates = selectedEstimates.filter { id in estimateOptions.contains { $0.id == id } }
            selectedWorkers.formIntersection(workerOptions.map(\.id))
            return true
        } catch is CancellationError {
            return false
        } catch {
            self.error = (error as? APIError)?.message ?? "Unable to load project options. Retry."
            return false
        }
    }

    private func openEditor(_ row: OperationRow) async {
        busy = true; error = nil
        defer { busy = false }
        do {
            let result = try await session.business { api, token in
                try await api.operation("clients", token: token, membership: membership)
            }
            clients = (result as? [String: Any] ?? [:]).values.compactMap { $0 as? [[String: Any]] }
                .flatMap { $0 }.map { OperationRow(value: $0) }
            edit(row)
        } catch is CancellationError {
            return
        } catch {
            self.error = (error as? APIError)?.message ?? "Unable to load clients. Retry."
        }
    }
    private func changeLifecycle(_ row: OperationRow, archived: Bool?) async {
        guard !busy else { return }
        busy = true; error = nil; message = nil
        defer { busy = false }
        do {
            var body: [String: Any] = ["version": row.text("version")]
            if let archived { body["archived"] = archived }
            let target = "projects/" + row.id + (archived == nil ? "" : "/archive")
            _ = try await session.business { api, token in
                try await api.operation(target, token: token, membership: membership, method: archived == nil ? "DELETE" : "POST", body: body)
            }
            if let archived { message = archived ? "Project archived." : "Project restored." }
            else {
                if initialProjectID != nil { dismiss(); return }
                detailID = nil; detail = nil; message = "Project deleted."
            }
            await load()
        } catch is CancellationError {
            return
        } catch {
            self.error = (error as? APIError) == .conflict
                ? "The project changed or has linked records. Reload it before trying again."
                : (error as? APIError)?.message ?? "The project action could not be confirmed."
        }
    }

    private func save(_ row: OperationRow) async {
        guard !busy else { return }
        busy=true;error=nil;message=nil
        do {
            var body: [String:Any]=[:];var target=path;var method="POST"
            if project {
                for key in projectKeys {body[key]=values[key,default:""]};body["serviceAddress"]=Dictionary(uniqueKeysWithValues:addressKeys.map{($0,values[$0,default:""])});body["clientId"]=clientID;body["status"]=status
                let actualEnd = values["actualEndDate", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                body["actualEndDate"] = actualEnd.isEmpty ? NSNull() as Any : actualEnd
                guard let completion = Double(values["completionPercentage", default: ""]), (0...100).contains(completion) else {
                    error = "Enter a completion percentage from 0 to 100."
                    busy = false
                    return
                }
                body["completionPercentage"] = completion
                let tagText = values["tags", default: ""]
                let oldTags = row.value["tags"] as? [String] ?? []
                if tagText != oldTags.joined(separator: "\n") {
                    body["tags"] = tagText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                }
                if !row.id.isEmpty { body["version"]=row.value["version"];target += "/"+row.id;method="PATCH" }
                else {
                    let budgetText = values["budget", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                    let budget = budgetText.isEmpty ? 0 : Double(budgetText.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: "."))
                    guard let budget, budget.isFinite, budget >= 0 else {
                        error = "Enter a valid budget."
                        busy = false
                        return
                    }
                    let start = values["startDate", default: ""]
                    let end = values["estimatedEndDate", default: ""]
                    guard !values["name", default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          !start.isEmpty, !end.isEmpty, end >= start else {
                        error = "Enter a project name and valid dates with the end on or after the start."
                        busy = false
                        return
                    }
                    body["creationRequestId"] = creationRequestID.uuidString.lowercased()
                    body["linkEstimateIds"] = selectedEstimates
                    body["assignedEmployees"] = selectedWorkers.sorted()
                    body["additionalLocations"] = additionalLocations
                    body["originalBudget"] = budget
                    body["currentBudget"] = budget
                }
            } else {
                let data=Dictionary(uniqueKeysWithValues:financeKeys.map{($0,values[$0,default:""])})
                if let version=row.value["version"] {body=["version":version,"data":data];target += "/"+row.id;method="PUT"}
                else {body=["records":[["id":row.id,"data":data]]]}
            }
            let result = try await session.business {api,token in try await api.operation(target,token:token,membership:membership,method:method,body:body)}
            message = "Saved"
            if project && row.id.isEmpty {
                appliedArchive = false; showArchived = false
                page = 1
                selected = nil
                if let id = (result as? [String: Any])?["id"] as? String { await openDetail(id) }
                else { await load(page: 1) }
            } else { await load() }
        } catch { self.error=(error as? APIError)?.message ?? "Save was not confirmed. Reload before retrying." }
        busy=false
    }
}


private struct NativeInvitations: View {
    @ObservedObject var session: Session
    let membership: String
    @State private var positions: [OperationRow] = []
    @State private var invitations: [OperationRow] = []
    @State private var email = ""
    @State private var position = ""
    @State private var requestID = UUID().uuidString.lowercased()
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?
    var body: some View {
        Form {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if let message { Text(message) }
            Button("Refresh / retry") { Task { await load() } }.disabled(busy)
            TextField("Employee email",text:$email).textInputAutocapitalization(.never).keyboardType(.emailAddress).disabled(busy)
            Picker("Position",selection:$position) { Text("Select position").tag("");ForEach(positions){Text($0.title).tag($0.id)} }.disabled(busy)
            Button("Send invitation email") { Task { await action("employee-account-invitations",["requestId":requestID,"email":email.trimmingCharacters(in:.whitespacesAndNewlines),"positionId":position,"delivery":"email"]) } }.disabled(busy || email.isEmpty || position.isEmpty)
            ForEach(invitations) { row in
                Text(row.text("email"));Text("Delivery: "+row.text("deliveryStatus")+" · "+row.text("status"))
                if row.text("acceptedAt").isEmpty && row.text("revokedAt").isEmpty {
                    Button("Resend invitation") { Task { await action("employee-account-invitations/"+row.id+"/resend",[:]) } }.disabled(busy)
                    Button("Revoke invitation",role:.destructive) { Task { await action("employee-account-invitations/"+row.id+"/revoke",[:]) } }.disabled(busy)
                }
            }
        }.workspaceSurface().navigationTitle("Company invitations").task { await load() }
    }
    private func load() async {
        busy=true;error=nil;positions=[];invitations=[];defer{busy=false}
        do {
            let p=try await session.business {api,token in try await api.operation("account/positions",token:token,membership:membership)} as? [String:Any] ?? [:]
            positions=(p["positions"] as? [[String:Any]] ?? []).map{OperationRow(value:$0)}
            let i=try await session.business {api,token in try await api.operation("employee-account-invitations",token:token,membership:membership)} as? [String:Any] ?? [:]
            invitations=(i["invitations"] as? [[String:Any]] ?? []).map{OperationRow(value:$0)}
        } catch {self.error=(error as? APIError)?.message ?? "Unable to load. Retry."}
    }
    private func action(_ path:String,_ body:[String:Any]) async {
        busy=true;error=nil;message=nil
        do {
            let result=try await session.business {api,token in try await api.operation(path,token:token,membership:membership,method:"POST",body:body)} as? [String:Any] ?? [:]
            message=result["replayed"] as? Bool == true ? "Existing request found. Check delivery status; resend if needed." : "Request recorded. Check delivery status."
            email="";requestID=UUID().uuidString.lowercased();await load()
        }catch{self.error=(error as? APIError)?.message ?? "Delivery was not confirmed. Refresh status before retrying."}
        busy=false
    }
}

private struct InventoryPackingIcon: View {
    let start: Date?
    static let duration = 2.43

    var body: some View {
        Color.clear.frame(width: 20, height: 20)
            .overlay(alignment: .topLeading) {
                TimelineView(.animation(paused: start == nil)) { timeline in
                    let elapsed = start.map { timeline.date.timeIntervalSince($0) } ?? 0
                    Canvas { context, _ in
                        drawPacking(in: context, time: elapsed >= Self.duration ? 0 : elapsed * 2600 / Self.duration)
                    }
                    .frame(width: 36, height: 50)
                    .clipped()
                    .offset(x: -4, y: -15)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func drawPacking(in context: GraphicsContext, time: Double) {
        let half = 25.0, rim = 46.7
        typealias Point = (x: Double, y: Double, z: Double)
        func phase(_ from: Double, _ to: Double) -> Double { min(1, max(0, (time - from) / (to - from))) }
        func ease(_ p: Double) -> Double { p * p * (3 - 2 * p) }

        let angle = 2.39 * (ease(phase(280, 650)) - ease(phase(1480, 1800)))
        let ship = phase(1950, 2550)
        let pullback = 9 * sin(.pi / 2 * phase(1830, 1950)) * (1 - ship)
        let x = 14 + (165 * ship * ship - pullback) * 0.2
        let y = 30 - 3 * ship
        context.drawLayer { layer in
            let ink = GraphicsContext.Shading.color(.white)
            if ship > 0 && ship < 1 {
                var trail = Path()
                for (dy, trailing) in [(-3.0, 0.0), (0, 3), (3, 0)] {
                    let end = x - 10 - trailing
                    trail.move(to: CGPoint(x: end - 3 - ship * 7, y: y + dy))
                    trail.addLine(to: CGPoint(x: end, y: y + dy))
                }
                var faded = layer
                faded.opacity = 0.55 * sin(.pi * ship)
                faded.stroke(trail, with: ink, style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            }
            layer.translateBy(x: x, y: y)
            layer.scaleBy(x: 0.2, y: 0.2)
            layer.rotate(by: .radians(-0.085 * ship))

            func path(_ points: [Point], in layer: GraphicsContext, face: Bool = false, width: Double = 8.4, rounding: [Double] = []) {
                let projected = points.map { CGPoint(x: ($0.x - $0.y) * 0.84, y: ($0.x + $0.y) * 0.485 - $0.z) }
                var shape = Path()
                if let last = projected.last, !rounding.isEmpty {
                    shape.move(to: CGPoint(x: (projected[0].x + last.x) / 2, y: (projected[0].y + last.y) / 2))
                    for (index, point) in projected.enumerated() {
                        if rounding[index] == 0 { shape.addLine(to: point) }
                        else { shape.addArc(tangent1End: point, tangent2End: projected[(index + 1) % projected.count], radius: rounding[index]) }
                    }
                } else {
                    shape.addLines(projected)
                }
                if face {
                    shape.closeSubpath()
                    var mask = layer
                    mask.blendMode = .destinationOut
                    mask.fill(shape, with: .color(.white))
                }
                layer.stroke(shape, with: ink, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }

            func flap(_ side: Double) {
                let hinge = side * half
                let edge = hinge - side * half * cos(angle)
                let rise = rim + half * sin(angle)
                path([(-half, hinge, rim), (half, hinge, rim), (half, edge, rise), (-half, edge, rise)], in: layer, face: true)
            }

            path([(-half, -half, rim), (half, -half, rim), (half, half, rim), (-half, half, rim)], in: layer, face: true, rounding: [9.25, 0, 0, 0])
            if angle > 0 {
                flap(-1)
                if time > 640 && time < 1480 {
                    let fall = phase(770, 1230)
                    let base = 98 - 94 * fall * fall + 5 * sin(.pi * phase(1230, 1450))
                    let top = base + rim * 0.38
                    let a = 9.5, width = 3.2
                    var parcel = layer
                    parcel.opacity = phase(640, 770)
                    parcel.translateBy(x: -8 * (1 - fall), y: 0)
                    parcel.rotate(by: .radians(-0.16 * (1 - fall)))
                    path([(-a, -a, top), (a, -a, top), (a, -a, base), (a, a, base), (-a, a, base), (-a, a, top)],
                         in: parcel, face: true, width: width, rounding: Array(repeating: 3.5, count: 6))
                    path([(-a, a, top), (a, a, top), (a, -a, top)], in: parcel, width: width)
                    path([(a, a, top), (a, a, base)], in: parcel, width: width)
                    path([(-a, 0, top), (a, 0, top)], in: parcel, width: width)
                }
            } else {
                path([(-half, 0, rim), (half, 0, rim)], in: layer)
            }
            path([(-half, half, rim), (half, half, rim), (half, -half, rim), (half, -half, 0), (half, half, 0), (-half, half, 0)],
                 in: layer, face: true, rounding: [0, 0, 0, 9.25, 9.25, 9.25])
            path([(half, half, rim), (half, half, 0)], in: layer)
            if angle > 0 { flap(1) }
        }
    }
}

private struct ProjectDocumentation: View {
    enum SectionKind: String, CaseIterable {
        case documents, files
        var title: String { rawValue.capitalized }
        var uploadLabel: String { self == .documents ? "Upload document" : "Upload file" }
    }

    let session: Session
    let membership: String
    let projectID: String
    let canUpload: Bool
    @Environment(\.openURL) private var openURL
    @State private var rows: [OperationRow] = []
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?
    @State private var status: String?
    @State private var importing = false
    @State private var selectedKind: SectionKind = .documents
    private var path: String { "projects/\(projectID)/attachments" }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if let status { Text(status) }
            if busy { ProgressView() }
            if !loaded && !busy { Button("Retry") { Task { await load() } } }
            ForEach(SectionKind.allCases, id: \.self) { kind in
                Section(kind.title) {
                    if canUpload {
                        Button(kind.uploadLabel) { selectedKind = kind; importing = true }
                            .disabled(!loaded || busy)
                    }
                    let items = rows.filter { $0.text("kind") == kind.rawValue }
                    if loaded && items.isEmpty { Text("No \(kind.rawValue) uploaded yet.").foregroundStyle(.secondary) }
                    ForEach(items) { item in
                        Button { Task { await download(item) } } label: {
                            Label(item.text("name"), systemImage: "arrow.down.circle")
                        }
                        .disabled(busy)
                    }
                }
            }
        }
        .navigationTitle("Documentation")
        .task { await load() }
        .refreshable { await load() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            let kind = selectedKind
            Task { await upload(result, kind: kind) }
        }
    }

    private func load() async {
        guard !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            let result = try await session.business { api, token in
                try await api.operation(path, token: token, membership: membership)
            }
            rows = try APIClient.operationRows(result)
            loaded = true
        } catch is CancellationError {
            return
        } catch {
            self.error = (error as? APIError)?.message ?? "Could not load attachments."
        }
    }

    private func upload(_ result: Result<URL, Error>, kind: SectionKind) async {
        guard !busy else { return }
        busy = true; error = nil; status = nil
        defer { busy = false }
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let maxBytes = 10 * 1024 * 1024
            guard let bytes = try handle.read(upToCount: maxBytes + 1), !bytes.isEmpty, bytes.count <= maxBytes else {
                error = "Choose a nonempty file no larger than 10 MB."
                return
            }
            let name = url.lastPathComponent
            let saved = try await session.business { api, token in
                try await api.uploadProjectAttachment(path + "/" + kind.rawValue, token: token, membership: membership, name: name, bytes: bytes)
            }
            rows.insert(saved, at: 0)
            status = "Uploaded \(saved.text("name"))."
        } catch {
            self.error = (error as? APIError)?.message ?? error.localizedDescription
        }
    }

    private func download(_ item: OperationRow) async {
        busy = true; error = nil
        defer { busy = false }
        do {
            let result = try await session.business { api, token in
                try await api.operation(path + "/" + item.id + "/download", token: token, membership: membership)
            }
            guard let value = result as? [String: Any], let link = value["url"] as? String,
                  let url = URL(string: link), url.scheme == "https" else { throw APIError.invalidResponse }
            openURL(url)
        } catch {
            self.error = (error as? APIError)?.message ?? "Could not download the attachment."
        }
    }
}
