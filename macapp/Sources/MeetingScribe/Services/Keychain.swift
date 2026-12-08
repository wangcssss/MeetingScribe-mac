import MeetingCore
import Foundation
import Security

/// Keychain 存取 API Key。
///
/// 和 `AppState.storeDirectory` 一样，**存储位置必须可注入**：
/// 测试不能往用户真实钥匙串里写东西 —— 那会把用户自己配的 Key 冲掉。
/// 默认的 `.default` 才是 App 真正使用的那一份。
public enum Keychain {

    /// 一条具体的钥匙串条目（service + account 定位一项凭据）。
    public struct Store: Sendable {
        public let service: String
        public let account: String

        public init(service: String, account: String) {
            self.service = service
            self.account = account
        }

        /// App 实际使用的位置。
        public static let `default` = Store(service: "com.local.meetingscribe",
                                            account: "minimax-api-key")

        public func read() -> String? {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data else { return nil }
            let key = String(data: data, encoding: .utf8)
            return (key?.isEmpty == false) ? key : nil
        }

        public func save(_ key: String) {
            delete()
            guard !key.isEmpty else { return }
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                kSecValueData as String: key.data(using: .utf8)!,
            ]
            SecItemAdd(query as CFDictionary, nil)
        }

        public func delete() {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(query as CFDictionary)
        }
    }

    // MARK: - 默认位置的快捷方式（App 用）

    public static func readAPIKey() -> String? { Store.default.read() }
    public static func saveAPIKey(_ key: String) { Store.default.save(key) }
    public static func deleteAPIKey() { Store.default.delete() }
}
