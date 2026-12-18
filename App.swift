import LocalAuthentication
import ReplayKit
import SwiftUI
import UIKit

@main
struct CenControlApp: App {
    @StateObject private var agent = Agent()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup { Home().environmentObject(agent) }
            .onChange(of: phase) { p in agent.active = p == .active }
    }
}

/// A request from the website to see this screen.
struct Ask: Equatable { let id: String; let name: String; let reason: String; let ok: Bool }

/// Asks the server every five seconds while the app is open. iOS does not let it run in the background,
/// so the person must have the app open to see a request. That is on purpose: nothing happens unseen.
@MainActor
final class Agent: ObservableObject {
    @Published var enrolled = !Shared.key.isEmpty
    @Published var online = false
    @Published var error = ""
    @Published var ask: Ask?
    @Published var sharing = false
    var active = true { didSet { if active { Task { await poll() } } } }
    private var timer: Timer?
    private var asked: (id: String, at: Date)?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in await self?.tick() } }
        Task { await poll() }
    }

    private func tick() async {
        sharing = Shared.sentAt.map { Date().timeIntervalSince($0) < 6 } ?? false
        if active { await poll() }
        // Nobody answered: say no, the same as the Windows and Android apps.
        if let a = asked, ask?.ok == false, Date().timeIntervalSince(a.at) > 45 { await answer(false) }
    }

    /// The link from the website looks like https://server/#TOKEN.
    func connect(_ link: String) async {
        error = ""
        guard let u = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = u.scheme, let host = u.host,
              let token = u.fragment, token.count >= 8, token.count <= 40 else { error = L("This is not a CenControl link."); return }
        let server = "\(scheme)://\(host)" + (u.port.map { ":\($0)" } ?? "")
        do {
            let r = try await Shared.agent(["op": "enroll", "token": token, "model": model(), "os": UIDevice.current.systemVersion, "platform": "ios", "name": UIDevice.current.name], server: server, key: "")
            guard let key = r["key"] as? String, !key.isEmpty else { throw Shared.Failure(errorDescription: L("Could not reach the server.")) }
            Shared.server = server; Shared.key = key; Shared.session = ""
            enrolled = true
            await poll()
        } catch { self.error = error.localizedDescription }
    }

    func disconnect() { Shared.key = ""; Shared.server = ""; Shared.session = ""; enrolled = false; online = false; ask = nil }

    func poll() async {
        guard enrolled else { return }
        let passcode = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        do {
            // An iPhone with a passcode is always encrypted. CenControl cannot manage an iPhone, so managed is false.
            let r = try await Shared.agent(["op": "poll", "os": UIDevice.current.systemVersion, "managed": false, "encrypted": passcode, "passcode": passcode, "state": "active", "mac": ""])
            online = true; error = ""
            for c in r["commands"] as? [[String: Any]] ?? [] {
                if let id = c["id"] as? String { _ = try? await Shared.agent(["op": "ack", "id": id, "ok": false, "note": L("This iPhone cannot do that.")]) }
            }
            if let s = r["session"] as? [String: Any], let id = s["id"] as? String {
                let a = Ask(id: id, name: s["name"] as? String ?? "?", reason: s["reason"] as? String ?? "", ok: s["ok"] as? Bool ?? false)
                if !a.ok, asked?.id != id { asked = (id, Date()) }
                ask = a
            } else {
                ask = nil; Shared.session = ""
            }
        } catch {
            online = false
            self.error = error.localizedDescription
            if error.localizedDescription == "This device is not enrolled." { disconnect() }
        }
    }

    func answer(_ yes: Bool) async {
        guard let a = ask else { return }
        do {
            let r = try await Shared.agent(["op": "session", "id": a.id, "answer": yes ? "active" : "declined"])
            if yes, r["ok"] as? Bool == true { Shared.session = a.id }
        } catch { self.error = error.localizedDescription }
        asked = nil
        await poll()
    }

    func stop() async {
        guard let a = ask else { return }
        Shared.session = ""
        _ = try? await Shared.agent(["op": "session", "id": a.id, "answer": "ended"])
        await poll()
    }

    private func model() -> String {
        var u = utsname(); uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

struct Home: View {
    @EnvironmentObject var agent: Agent
    @State private var link = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !agent.enrolled { enroll } else { status }
                    if !agent.error.isEmpty { Text(agent.error).foregroundStyle(.red) }
                }.padding(20).frame(maxWidth: 560, alignment: .leading)
            }.navigationTitle("CenControl")
        }
    }

    private var enroll: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Connect this iPhone")).font(.title2.bold())
            Text(L("On the CenControl website: Device Enrollment → iOS → Create token → Set up → Copy link. Then press Paste link here."))
            TextField("https://…/#TOKEN", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
            HStack {
                Button(L("Paste link")) { link = UIPasteboard.general.string ?? "" }.buttonStyle(.bordered)
                Button(L("Connect")) { Task { await agent.connect(link) } }.buttonStyle(.borderedProminent).disabled(link.isEmpty)
            }
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(agent.online ? L("Online") : L("Offline"), systemImage: agent.online ? "checkmark.circle.fill" : "wifi.slash")
                .foregroundStyle(agent.online ? .green : .secondary).font(.headline)
            Text(L("Keep this app open when someone asks to see your screen."))
            Text(L("Nobody can see your screen until you say yes here and start the broadcast.")).foregroundStyle(.secondary).font(.footnote)
            if let a = agent.ask { request(a) }
            Divider()
            Button(L("Disconnect this iPhone"), role: .destructive) { agent.disconnect() }
        }
    }

    @ViewBuilder private func request(_ a: Ask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !a.ok {
                Text("\(a.name) \(L("wants to see your screen"))").font(.title3.bold())
                if !a.reason.isEmpty { Text("\(L("Reason:")) \(a.reason)") }
                Text(L("They can only look. They cannot touch or control this iPhone.")).font(.footnote)
                HStack {
                    Button(L("Allow")) { Task { await agent.answer(true) } }.buttonStyle(.borderedProminent)
                    Button(L("Decline"), role: .destructive) { Task { await agent.answer(false) } }.buttonStyle(.bordered)
                }
            } else if agent.sharing {
                Text(L("Sharing your screen. Stop it from the red bar at the top, or from Control Center.")).font(.headline).foregroundStyle(.red)
                Button(L("Stop sharing"), role: .destructive) { Task { await agent.stop() } }.buttonStyle(.borderedProminent)
            } else {
                Text(L("Now press the round button below, then Start Broadcast.")).font(.headline)
                BroadcastButton().frame(width: 72, height: 72)
                Button(L("Stop sharing"), role: .destructive) { Task { await agent.stop() } }.buttonStyle(.bordered)
            }
        }.padding(16).background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
    }
}

/// Apple's own Start Broadcast button. Only Apple's sheet can start a screen broadcast.
struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 72, height: 72))
        v.preferredExtension = Shared.broadcastID
        v.showsMicrophoneButton = false
        return v
    }
    func updateUIView(_ v: RPSystemBroadcastPickerView, context: Context) {}
}
