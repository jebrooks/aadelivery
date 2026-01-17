import Foundation

enum SecretsStore {
  static func value(forKey key: String) -> String? {
    guard let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
          let data = try? Data(contentsOf: url),
          let plist = try? PropertyListSerialization.propertyList(from: data,
                                                                  options: [],
                                                                  format: nil),
          let dict = plist as? [String: Any],
          let raw = dict[key] as? String else {
      return nil
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
