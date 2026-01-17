import Foundation

enum SquarespaceClient {
  private static let fulfillmentsBaseURL = URL(
    string: "https://api.squarespace.com/1.0/commerce/orders/"
  )!

  static func createFulfillment(orderId: String) async {
    guard let token = squarespaceToken else {
      print("Squarespace API token missing; cannot create fulfillment.")
      return
    }
    print("Squarespace fulfillment request starting for \(orderId).")
    let url = fulfillmentsBaseURL
      .appendingPathComponent(orderId)
      .appendingPathComponent("fulfillments")

    let payload = FulfillmentRequest(
      shouldSendNotification: true,
      shipments: [
        Shipment(
          shipDate: iso8601String(Date()),
          carrierName: "AllAboard VA",
          service: "Same-Day Delivery",
          trackingNumber: orderId,
          trackingUrl: "https://all-aboard-status.vercel.app/track/\(orderId)"
        )
      ]
    )

    do {
      let data = try JSONEncoder().encode(payload)
      var request = URLRequest(url: url)
      request.httpMethod = "POST"
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      request.setValue("aadelivery", forHTTPHeaderField: "User-Agent")
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = data

      let (responseData, response) = try await URLSession.shared.data(for: request)
      let bodyText = String(data: responseData, encoding: .utf8) ?? ""
      if let httpResponse = response as? HTTPURLResponse {
        print(
          "Squarespace fulfillment response \(orderId): \(httpResponse.statusCode) \(bodyText)"
        )
        guard (200...299).contains(httpResponse.statusCode) else {
          return
        }
        print("Squarespace fulfillment created for \(orderId).")
      } else {
        print("Squarespace fulfillment response missing for \(orderId).")
      }
    } catch {
      print("Squarespace fulfillment error for \(orderId): \(error)")
    }
  }

  private static var squarespaceToken: String? {
    if let secret = SecretsStore.value(forKey: "SquarespaceAPIToken") {
      return secret
    }
    guard let raw = Bundle.main.object(
      forInfoDictionaryKey: "SquarespaceAPIToken"
    ) as? String else {
      return nil
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func iso8601String(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
  }
}

private struct FulfillmentRequest: Codable {
  let shouldSendNotification: Bool
  let shipments: [Shipment]
}

private struct Shipment: Codable {
  let shipDate: String
  let carrierName: String
  let service: String
  let trackingNumber: String
  let trackingUrl: String
}
