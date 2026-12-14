import SwiftUI

/// Joining a household (household prompt 02): scan or paste an invite → confirm → connect → done.
/// The confirm step names what happens to a solo board you already have.
struct HouseholdJoinSheet: View {
    let service: HouseholdPeerService
    let store: HouseholdStore
    /// Set when arriving from a scanned / opened link; nil starts at the scanner.
    @State var invite: HouseholdInvite?

    @Environment(\.dismiss) private var dismiss
    @State private var myName = ""
    @State private var bringChores = true
    @State private var pasted = ""
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            Group {
                switch service.joinState {
                case .idle, .failed:
                    if let invite { confirm(invite) } else { start }
                case .searching(let name):
                    progress(name)
                case .joined(let name):
                    done(name)
                }
            }
            .navigationTitle("Join a household")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isJoined ? "Done" : "Cancel") {
                        service.resetJoin()
                        dismiss()
                    }
                    .accessibilityIdentifier("household.join.close")
                }
            }
        }
        .onAppear {
            if myName.isEmpty, store.myName != "You" { myName = store.myName }
        }
        .sheet(isPresented: $scanning) {
            HouseholdInviteScanView { scanned in
                invite = scanned
                scanning = false
            }
        }
    }

    private var isJoined: Bool { if case .joined = service.joinState { return true } else { return false } }

    private var start: some View {
        Form {
            Section {
                Button { scanning = true } label: { Label("Scan an invite code", systemImage: "qrcode.viewfinder") }
                    .accessibilityIdentifier("household.join.scan")
            } footer: {
                Text("On the other phone: Household → Household → Invite someone.")
            }
            Section("Or paste an invite link") {
                TextField("snappet://household/join?…", text: $pasted)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("household.join.link")
                Button("Use link") { invite = HouseholdInvite(string: pasted) }
                    .disabled(HouseholdInvite(string: pasted) == nil)
                    .accessibilityIdentifier("household.join.useLink")
            }
        }
    }

    private func confirm(_ invite: HouseholdInvite) -> some View {
        let chores = store.board.activeChores.count
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Join \(invite.name.isEmpty ? "this household" : invite.name)?").font(.title3.weight(.semibold))
                    Text("You'll share one chore board, and work towards the same goal.")
                        .snappetDetail()
                }
                .padding(.vertical, 4)
            }
            if case .failed(let message) = service.joinState {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(SnappetColor.perfHard)
                        .accessibilityIdentifier("household.join.error")
                }
            }
            Section("Your name in the household") {
                TextField("Your name", text: $myName)
                    .accessibilityIdentifier("household.join.name")
            }
            if chores > 0 {
                Section {
                    Toggle("Bring my \(chores) chore\(chores == 1 ? "" : "s")", isOn: $bringChores)
                } footer: {
                    Text("Your current board is kept on this phone, along with the XP it earned.")
                }
            }
            Section {
                Button {
                    service.join(invite, myName: myName, bringChores: bringChores)
                } label: {
                    Text("Join")
                }
                .buttonStyle(SnappetWidePrimaryStyle())
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .disabled(myName.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("household.join.confirm")
            } footer: {
                Text("Keep both phones on the same Wi-Fi with Snappet open.")
            }
        }
    }

    private func progress(_ name: String) -> some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Looking for \(name.isEmpty ? "the household" : name) on this Wi-Fi…").snappetTitle()
            Text("Keep the invite code open on the other phone.").snappetDetail()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func done(_ name: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "house.fill").font(.system(size: 54, weight: .light)).foregroundStyle(SnappetColor.brand)
            Text("You're in \(name)").font(.title3.weight(.semibold))
                .accessibilityIdentifier("household.join.done")
            Text("Your board now matches everyone else's.").snappetDetail()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// The join sheet's scanner (its own sheet, over the join sheet): the camera, and since prompt 340 **Choose from
/// Photos**, so a screenshot of an invite code works as in every other scanner (prompt 201). An invite goes to
/// `onScan` (the join sheet closes this one and asks its question); another kind of Snappet code is handed on to
/// where it belongs by the shared scanner parts.
struct HouseholdInviteScanView: View {
    let onScan: (HouseholdInvite) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(SuiteRouter.self) private var router

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                SnappetScannerView(prompt: "Point at the invite code on the other phone",
                                   foreignHint: "That isn't a household invite.",
                                   decode: { HouseholdInvite(string: $0) },
                                   onScan: onScan)
                    .accessibilityIdentifier("household.join.scanner")
                PhotoCodePickerRow(idPrefix: "household.join.scanner", tint: SnappetColor.brand,
                                   decode: { HouseholdInvite(string: $0) },
                                   onFound: onScan)
            }
            .padding(.vertical, 12)
            .navigationTitle("Scan invite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                // UI-test seam (prompts 339 / 340): the simulator has no camera, so canned codes go through the
                // real parser and the same paths a scan runs. Only on the in-memory test store with its own argument.
                if Self.showsScanSample(ProcessInfo.processInfo.arguments) {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Sample") {
                            if let scanned = HouseholdInvite(string: Self.uiTestSampleCode) { onScan(scanned) }
                        }
                        .accessibilityIdentifier("household.join.scan.sample")
                        // Another kind of Snappet code (a routine): what the scanner does with one.
                        Button("Other") {
                            SnappetLinkHandoff.open(RoutineShareView.uiTestSampleCode, router: router, dismiss: dismiss)
                        }
                        .accessibilityIdentifier("household.join.scan.other")
                    }
                }
            }
        }
    }

    /// Launch argument that shows the canned-scan buttons (UI tests only).
    static let uiTestScanSampleArgument = "-uiTestHouseholdScanSample"
    /// Pure: the buttons show only on the in-memory test store AND with their own argument.
    static func showsScanSample(_ arguments: [String]) -> Bool {
        UITestStore.isFreshStore(arguments) && arguments.contains(uiTestScanSampleArgument)
    }
    /// The code the seam feeds in: what the invite sheet draws (`invite.url`), for a made-up household.
    static let uiTestSampleCode = HouseholdInvite(
        householdID: UUID(uuidString: "5A3B1C00-0000-4000-8000-000000000339")!, name: "Sample House",
        token: Data(repeating: 0x39, count: 32), expires: Date(timeIntervalSince1970: 4_102_444_800)).url.absoluteString
}
