import Foundation

/// The SFTP connections saved in Basil, for Mint's list of servers: the one thing that the two apps
/// share. Mint only reads them. Passwords are in the Keychain, not here, and ssh asks for its own.
public enum BasilServers {
    /// The settings as Basil saves them; other fields than the connections are not looked at.
    public static func read(_ settings: Data, home: URL) -> [SSHHost] {
        struct Settings: Decodable { var connections: [Failable]? }
        // One that cannot be read must not hide the others.
        struct Failable: Decodable {
            var value: Connection?
            init(from decoder: any Decoder) { value = try? Connection(from: decoder) }
        }
        struct Connection: Decodable { var name: String?; var target: Target }
        struct Target: Decodable { var service, host: String; var port: Int?; var user: String?; var authentication: Login? }
        struct Login: Decodable { var keyFile: [String: String]? }

        return ((try? JSONDecoder().decode(Settings.self, from: settings))?.connections ?? []).compactMap(\.value).compactMap { connection in
            let target = connection.target, user = target.user.flatMap { $0.isEmpty ? nil : $0 }
            let address = (user.map { $0 + "@" } ?? "") + target.host
            guard target.service == "sftp", SSHHosts.isSafe(target.host), SSHHosts.isSafe(address) else { return nil }
            var arguments = ["ssh"]
            if let port = target.port {
                guard (1...65535).contains(port) else { return nil }
                arguments += ["-p", String(port)]
            }
            if let key = target.authentication?.keyFile?["_0"], !key.isEmpty {
                let path = key.hasPrefix("~/") ? home.appendingPathComponent(String(key.dropFirst(2))).path(percentEncoded: false) : key
                guard path.hasPrefix("/"), !path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
                arguments += ["-i", path]
            }
            let name = (connection.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).replacing("\n", with: " ")
            return SSHHost(name: name.isEmpty ? target.host : name, hostName: name.isEmpty ? nil : target.host, user: user, port: target.port,
                           arguments: arguments + [address], isFromBasil: true)
        }
    }

    /// The hosts of ssh's configuration, then Basil's without those that only name one of them.
    public static func merged(_ hosts: [SSHHost], _ basil: [SSHHost]) -> [SSHHost] {
        let known = Set(hosts.map(\.arguments))
        return hosts + basil.filter { !known.contains($0.arguments) }
    }
}
