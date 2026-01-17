import Foundation
import CryptoKit

struct S3StatusWriter {
  private let config: S3Config?

  init() {
    self.config = S3Config.load()
  }

  func uploadStatus(id: String, payload: DriverStatusPayload) async -> Bool {
    guard let config else {
      print("S3StatusWriter: missing S3 configuration.")
      return false
    }

    do {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .iso8601
      let data = try encoder.encode(payload)
      print("writing to s3: \(payload)")
      try await putObject(config: config, objectKey: "\(config.pathPrefix)\(id).json", data: data)
      return true
    } catch {
      print("S3StatusWriter: upload failed: \(error)")
      return false
    }
  }

  private func putObject(config: S3Config, objectKey: String, data: Data) async throws {
    let method = "PUT"
    let service = "s3"
    let host = "\(config.bucket).s3.\(config.region).amazonaws.com"
    let payloadHash = sha256Hex(data)
    let now = Date()
    let amzDate = formatAmzDate(now)
    let dateStamp = formatDateStamp(now)

    let canonicalUri = "/" + objectKey.split(separator: "/")
      .map { uriEncode(String($0)) }
      .joined(separator: "/")

    var headers: [String: String] = [
      "host": host,
      "x-amz-content-sha256": payloadHash,
      "x-amz-date": amzDate
    ]
    if let token = config.sessionToken, !token.isEmpty {
      headers["x-amz-security-token"] = token
    }

    let signedHeaderKeys = headers.keys.sorted()
    let canonicalHeaders = signedHeaderKeys.map { "\($0):\(headers[$0] ?? "")\n" }.joined()
    let signedHeaders = signedHeaderKeys.joined(separator: ";")

    let canonicalRequest = [
      method,
      canonicalUri,
      "",
      canonicalHeaders,
      signedHeaders,
      payloadHash
    ].joined(separator: "\n")

    let credentialScope = "\(dateStamp)/\(config.region)/\(service)/aws4_request"
    let stringToSign = [
      "AWS4-HMAC-SHA256",
      amzDate,
      credentialScope,
      sha256Hex(Data(canonicalRequest.utf8))
    ].joined(separator: "\n")

    let signingKey = makeSigningKey(secretKey: config.secretAccessKey,
                                    dateStamp: dateStamp,
                                    region: config.region,
                                    service: service)
    let signature = hmacSHA256Hex(key: signingKey, data: Data(stringToSign.utf8))

    let authorization = [
      "AWS4-HMAC-SHA256 Credential=\(config.accessKeyId)/\(credentialScope)",
      "SignedHeaders=\(signedHeaders)",
      "Signature=\(signature)"
    ].joined(separator: ", ")

    guard let url = URL(string: "https://\(host)\(canonicalUri)") else {
      throw NSError(domain: "S3StatusWriter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid S3 URL."])
    }

    var request = URLRequest(url: url)
    request.httpMethod = method
    request.httpBody = data
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(authorization, forHTTPHeaderField: "Authorization")
    request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
    request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
    request.setValue(host, forHTTPHeaderField: "Host")
    if let token = config.sessionToken, !token.isEmpty {
      request.setValue(token, forHTTPHeaderField: "x-amz-security-token")
    }

    let (_, response) = try await URLSession.shared.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse,
          (200...299).contains(httpResponse.statusCode) else {
      throw NSError(domain: "S3StatusWriter",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "S3 PUT failed."])
    }
  }
}

struct DriverStatusPayload: Codable {
  let id: String
  let customerName: String
  let status: String
  let driverLocation: DriverLocation
  let destination: Destination
  let eta: Date?
  let deliveredAt: Date?

  struct DriverLocation: Codable {
    let lat: Double?
    let lng: Double?
    let timestamp: Date
    let heading: Double?
  }

  struct Destination: Codable {
    let lat: Double
    let lng: Double
    let address: String
  }
}

struct S3Config {
  let bucket: String
  let region: String
  let pathPrefix: String
  let accessKeyId: String
  let secretAccessKey: String
  let sessionToken: String?

  static func load() -> S3Config? {
    guard let bucket = readInfo("S3BucketName"),
          let region = readInfo("S3Region"),
          let accessKeyId = SecretsStore.value(forKey: "AWSAccessKeyId") ?? readInfo("AWSAccessKeyId"),
          let secretAccessKey = SecretsStore.value(forKey: "AWSSecretAccessKey") ?? readInfo("AWSSecretAccessKey") else {
      return nil
    }
    let rawPrefix = readInfo("S3PathPrefix") ?? "deliveries/"
    let pathPrefix = rawPrefix.isEmpty || rawPrefix.hasSuffix("/") ? rawPrefix : "\(rawPrefix)/"
    let token = SecretsStore.value(forKey: "AWSSessionToken") ?? readInfo("AWSSessionToken")
    return S3Config(bucket: bucket,
                    region: region,
                    pathPrefix: pathPrefix,
                    accessKeyId: accessKeyId,
                    secretAccessKey: secretAccessKey,
                    sessionToken: token)
  }

  private static func readInfo(_ key: String) -> String? {
    guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
      return nil
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

private func formatAmzDate(_ date: Date) -> String {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.timeZone = TimeZone(secondsFromGMT: 0)
  formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
  return formatter.string(from: date)
}

private func formatDateStamp(_ date: Date) -> String {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.timeZone = TimeZone(secondsFromGMT: 0)
  formatter.dateFormat = "yyyyMMdd"
  return formatter.string(from: date)
}

private func sha256Hex(_ data: Data) -> String {
  let digest = SHA256.hash(data: data)
  return digest.map { String(format: "%02x", $0) }.joined()
}

private func hmacSHA256Hex(key: Data, data: Data) -> String {
  let key = SymmetricKey(data: key)
  let signature = HMAC<SHA256>.authenticationCode(for: data, using: key)
  return signature.map { String(format: "%02x", $0) }.joined()
}

private func makeSigningKey(secretKey: String,
                            dateStamp: String,
                            region: String,
                            service: String) -> Data {
  let kDate = hmacSHA256(key: Data(("AWS4" + secretKey).utf8), data: Data(dateStamp.utf8))
  let kRegion = hmacSHA256(key: kDate, data: Data(region.utf8))
  let kService = hmacSHA256(key: kRegion, data: Data(service.utf8))
  return hmacSHA256(key: kService, data: Data("aws4_request".utf8))
}

private func hmacSHA256(key: Data, data: Data) -> Data {
  let key = SymmetricKey(data: key)
  let signature = HMAC<SHA256>.authenticationCode(for: data, using: key)
  return Data(signature)
}

private func uriEncode(_ input: String) -> String {
  let unreserved = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~"
  return input.map { char -> String in
    if unreserved.contains(char) {
      return String(char)
    }
    let data = String(char).data(using: .utf8) ?? Data()
    return data.map { String(format: "%%%02X", $0) }.joined()
  }.joined()
}
