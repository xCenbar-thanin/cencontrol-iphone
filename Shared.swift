import Foundation

/// Settings the app and the screen-broadcast extension both read. They live in the shared App Group,
/// because an extension cannot see the app's own storage.
enum Shared {
    static let group = "group.com.cencontrol.app"
    static let broadcastID = "com.cencontrol.app.broadcast"
    private static var store: UserDefaults? { UserDefaults(suiteName: group) }

    static var server: String { get { text("server") } set { store?.set(newValue, forKey: "server") } }
    static var key: String { get { text("key") } set { store?.set(newValue, forKey: "key") } }
    /// The session the person said yes to. Empty means: nobody may see the screen.
    static var session: String { get { text("session") } set { store?.set(newValue, forKey: "session") } }
    /// Set by the extension with every picture, so the app can show that sharing is on.
    static var sentAt: Date? { get { store?.object(forKey: "sentAt") as? Date } set { store?.set(newValue, forKey: "sentAt") } }
    static var works: Bool { store != nil }
    private static func text(_ k: String) -> String { store?.string(forKey: k) ?? "" }

    /// HTTPS anywhere; plain HTTP only to an address on the local network, for testing.
    static func safe(_ server: String) -> Bool {
        guard let u = URLComponents(string: server), let h = u.host, u.user == nil, u.password == nil else { return false }
        if u.scheme == "https" { return true }
        guard u.scheme == "http" else { return false }
        return h.range(of: #"^(127\.0\.0\.1|10(\.\d{1,3}){3}|192\.168(\.\d{1,3}){2}|172\.(1[6-9]|2\d|3[01])(\.\d{1,3}){2})$"#, options: .regularExpression) != nil
    }

    struct Failure: LocalizedError { let errorDescription: String? }

    /// One JSON POST to /api/agent. The device proves itself with its key.
    static func agent(_ body: [String: Any], server: String = Shared.server, key: String = Shared.key) async throws -> [String: Any] {
        guard safe(server), let url = URL(string: server + "/api/agent") else { throw Failure(errorDescription: L("Use https://, or http:// on your own Wi-Fi only.")) }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, res) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(errorDescription: json["error"] as? String ?? L("Could not reach the server.")) }
        return json
    }
}

/// Khmer when the phone is set to Khmer, English otherwise.
func L(_ en: String) -> String {
    guard Locale.preferredLanguages.first?.hasPrefix("km") == true else { return en }
    return km[en] ?? en
}

private let km: [String: String] = [
    "Use https://, or http:// on your own Wi-Fi only.": "ប្រើ https:// ឬ http:// តែក្នុង Wi-Fi ផ្ទាល់ខ្លួនប៉ុណ្ណោះ។",
    "Could not reach the server.": "ភ្ជាប់ server មិនបាន។",
    "Connect this iPhone": "ភ្ជាប់ iPhone នេះ",
    "On the CenControl website: Device Enrollment → iOS → Create token → Set up → Copy link. Then press Paste link here.": "នៅលើ website CenControl៖ ចុះឈ្មោះឧបករណ៍ → iOS → បង្កើត token → រៀបចំ → Copy link។ បន្ទាប់មកចុច បិទភ្ជាប់ link នៅទីនេះ។",
    "Paste link": "បិទភ្ជាប់ link",
    "Connect": "ភ្ជាប់",
    "This is not a CenControl link.": "នេះមិនមែនជា link CenControl ទេ។",
    "Connected": "បានភ្ជាប់",
    "Keep this app open when someone asks to see your screen.": "ទុក app នេះឲ្យបើក ពេលមានគេសុំមើលអេក្រង់របស់អ្នក។",
    "Nobody can see your screen until you say yes here and start the broadcast.": "គ្មាននរណាអាចមើលអេក្រង់របស់អ្នកបានទេ រហូតដល់អ្នកយល់ព្រមនៅទីនេះ ហើយចាប់ផ្ដើម broadcast។",
    "wants to see your screen": "ចង់មើលអេក្រង់របស់អ្នក",
    "Reason:": "មូលហេតុ៖",
    "They can only look. They cannot touch or control this iPhone.": "គេអាចមើលបានតែប៉ុណ្ណោះ។ គេមិនអាចបញ្ជា iPhone នេះបានទេ។",
    "Allow": "យល់ព្រម",
    "Decline": "បដិសេធ",
    "Now press the round button below, then Start Broadcast.": "ឥឡូវចុចប៊ូតុងមូលខាងក្រោម រួចចុច Start Broadcast។",
    "Sharing your screen. Stop it from the red bar at the top, or from Control Center.": "កំពុងបង្ហាញអេក្រង់។ បិទវាពីរបារក្រហមខាងលើ ឬពី Control Center។",
    "Stop sharing": "ឈប់បង្ហាញ",
    "Open CenControl and press Allow first.": "បើក CenControl ហើយចុច យល់ព្រម ជាមុនសិន។",
    "The session ended.": "Session បានបញ្ចប់។",
    "Lost the connection to the server.": "ដាច់ការភ្ជាប់ជាមួយ server។",
    "Could not read the CenControl settings. Install the app again.": "អាន settings CenControl មិនបាន។ សូមដំឡើង app ម្ដងទៀត។",
    "Disconnect this iPhone": "ផ្ដាច់ iPhone នេះ",
    "Online": "Online",
    "Offline": "Offline",
    "This iPhone cannot do that.": "iPhone នេះធ្វើកិច្ចការនោះមិនបានទេ។",
]
