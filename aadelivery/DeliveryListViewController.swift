import CoreLocation
import MapKit
import UIKit

final class DeliveryListViewController: UITableViewController {

    private var items: [CustomerItem] = []
    private let ordersURL = URL(
        string:
            "https://api.squarespace.com/1.0/commerce/orders?fulfillmentStatus=PENDING"
    )!
    private let fulfillmentsBaseURL = URL(
        string: "https://api.squarespace.com/1.0/commerce/orders/"
    )!

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Select Destination"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")

        LocationProvider.shared.start()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDeliveryArrived(_:)),
            name: .deliveryArrived,
            object: nil
        )
        Task { await loadOrders() }
    }

    deinit {
        NotificationCenter.default.removeObserver(
            self,
            name: .deliveryArrived,
            object: nil
        )
    }

    private func loadOrders() async {
        do {
            let orders = try await fetchOrders()
            let filteredOrders = filterOrdersByPreferredDate(orders)
            let mappedItems = try await buildCustomerItems(from: filteredOrders)
            //let testItem = await buildTestItem()
            await MainActor.run {
                //self.items = [testItem] + mappedItems
                self.items = mappedItems
                self.tableView.reloadData()
            }
        } catch {
            print("Failed to load orders: \(error)")
        }
    }

    private var squarespaceToken: String? {
        guard
            let raw = Bundle.main.object(
                forInfoDictionaryKey: "SquarespaceAPIToken"
            ) as? String
        else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func fetchOrders() async throws -> [SquarespaceOrder] {
        guard let token = squarespaceToken else {
            throw NSError(
                domain: "SquarespaceAPI",
                code: 0,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Squarespace API token missing."
                ]
            )
        }
        var request = URLRequest(url: ordersURL)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("aadelivery", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
            (200...299).contains(httpResponse.statusCode)
        else {
            throw NSError(
                domain: "SquarespaceAPI",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Invalid Squarespace API response."
                ]
            )
        }

        let decoded = try JSONDecoder().decode(
            SquarespaceOrdersResponse.self,
            from: data
        )
        return decoded.result
    }

    func createFulfillment(for orderId: String) async {
        guard let token = squarespaceToken else {
            print("Squarespace API token missing; cannot create fulfillment.")
            return
        }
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
                    trackingUrl:
                        "https://all-aboard-status.vercel.app/track/\(orderId)"
                )
            ]
        )

        do {
            let data = try JSONEncoder().encode(payload)
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue(
                "Bearer \(token)",
                forHTTPHeaderField: "Authorization"
            )
            request.setValue("aadelivery", forHTTPHeaderField: "User-Agent")
            request.setValue(
                "application/json",
                forHTTPHeaderField: "Content-Type"
            )
            request.httpBody = data

            let (_, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                (200...299).contains(httpResponse.statusCode)
            else {
                print("Squarespace fulfillment failed for \(orderId).")
                return
            }
            print("Squarespace fulfillment created for \(orderId).")
        } catch {
            print("Squarespace fulfillment error for \(orderId): \(error)")
        }
    }

    private func iso8601String(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private func buildCustomerItems(from orders: [SquarespaceOrder])
        async throws -> [CustomerItem]
    {
        var results: [CustomerItem] = []

        for order in orders {
            guard let shipping = order.shippingAddress else { continue }
            let address = formattedAddress(from: shipping)
            let coordinate =
                await geocodeAddress(address)
                ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)

            let name = [shipping.firstName, shipping.lastName]
                .compactMap {
                    $0?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            let orderNumber = order.orderNumber ?? order.id
            let customerName = name.isEmpty ? "Customer" : name
            let phone = shipping.phone?.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            let titleParts = [
                "Order #\(orderNumber)", name.isEmpty ? nil : name,
            ].compactMap { $0 }
            let title =
                titleParts.isEmpty
                ? "Order" : titleParts.joined(separator: " — ")

            let deliveryNotes =
                firstCustomizationValue(
                    in: order,
                    matching: ["Delivery Notes / Gate Code"]
                ) ?? ""
            let deliveryDate = firstCustomizationValue(
                in: order,
                matching: ["Preferred Delivery Date"]
            )
            let deliveryWindow = firstCustomizationValue(
                in: order,
                matching: ["Preferred Time Window", "Preferred Time"]
            )
            let deliveryTime = [deliveryDate, deliveryWindow].compactMap { $0 }
                .joined(separator: " • ")
            let productNames = (order.lineItems ?? [])
                .compactMap {
                    $0.productName?.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                }
                .filter { !$0.isEmpty }

            results.append(
                CustomerItem(
                    id: orderNumber,
                    customerName: customerName,
                    customerPhone: phone?.isEmpty == false ? phone : nil,
                    productNames: productNames,
                    title: title,
                    fullAddress: address,
                    coordinate: coordinate,
                    deliveryInstructions: deliveryNotes,
                    deliveryTime: deliveryTime
                )
            )
        }

        return results
    }

    private func buildTestItem() async -> CustomerItem {
        let address = "5300 10th St N, Arlington, VA 22205"
        let coordinate =
            await geocodeAddress(address)
            ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
        return CustomerItem(
            id: "test-1",
            customerName: "Test Customer",
            customerPhone: "7034030897",
            productNames: ["Test Product"],
            title: "Test Address",
            fullAddress: address,
            coordinate: coordinate,
            deliveryInstructions: "this is a test!",
            deliveryTime: ""
        )
    }

    private func filterOrdersByPreferredDate(_ orders: [SquarespaceOrder])
        -> [SquarespaceOrder]
    {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        let datedOrders: [(SquarespaceOrder, Date)] = orders.compactMap {
            order in
            guard let preferredDate = preferredDeliveryDate(for: order) else {
                return nil
            }
            return (order, calendar.startOfDay(for: preferredDate))
        }

        guard !datedOrders.isEmpty else { return orders }

        let todaysOrders = datedOrders.filter {
            calendar.isDate($0.1, inSameDayAs: today)
        }.map { $0.0 }
        if !todaysOrders.isEmpty {
            return todaysOrders
        }

        let latestDate = datedOrders.map { $0.1 }.max() ?? today
        return datedOrders.filter {
            calendar.isDate($0.1, inSameDayAs: latestDate)
        }.map { $0.0 }
    }

    private func preferredDeliveryDate(for order: SquarespaceOrder) -> Date? {
        guard
            let dateText = firstCustomizationValue(
                in: order,
                matching: ["Preferred Delivery Date"]
            )
        else {
            return nil
        }
        return parsePreferredDate(dateText)
    }

    private func parsePreferredDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current

        let formats = ["yyyy-MM-dd", "MM/dd/yyyy"]
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }

    private func formattedAddress(from address: SquarespaceAddress) -> String {
        var lines: [String] = []
        if let address1 = address.address1, !address1.isEmpty {
            lines.append(address1)
        }
        if let address2 = address.address2, !address2.isEmpty {
            lines.append(address2)
        }

        let cityStatePostal = [
            address.city,
            address.state,
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: ", ")

        let postal =
            address.postalCode?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        let cityStateLine = [cityStatePostal, postal].filter { !$0.isEmpty }
            .joined(separator: " ")
        if !cityStateLine.isEmpty { lines.append(cityStateLine) }

        return lines.joined(separator: ", ")
    }

    private func firstCustomizationValue(
        in order: SquarespaceOrder,
        matching labels: [String]
    ) -> String? {
        for item in order.lineItems ?? [] {
            for customization in item.customizations ?? [] {
                if labels.contains(customization.label) {
                    let value = customization.value.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    if !value.isEmpty { return value }
                }
            }
        }
        return nil
    }

    private func geocodeAddress(_ address: String) async
        -> CLLocationCoordinate2D?
    {
        guard !address.isEmpty else { return nil }
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await geocoder.geocodeAddressString(address)
            return placemarks.first?.location?.coordinate
        } catch {
            print("Geocoding failed for address \(address): \(error)")
            return nil
        }
    }

    // MARK: table

    override func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int
    ) -> Int {
        items.count
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: "cell",
            for: indexPath
        )
        let item = items[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = item.title
        let productLine =
            item.productNames.isEmpty
            ? nil : item.productNames.joined(separator: "; ")
        let secondaryLines = [productLine, item.fullAddress].compactMap { $0 }
            .filter { !$0.isEmpty }
        content.secondaryText = secondaryLines.joined(separator: "\n")
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(
        _ tableView: UITableView,
        didSelectRowAt indexPath: IndexPath
    ) {
        tableView.deselectRow(at: indexPath, animated: true)

        let item = items[indexPath.row]
        let navVC = NavViewController(customerItem: item)
        if let navigationController {
            navigationController.pushViewController(navVC, animated: true)
        } else {
            present(navVC, animated: true)
        }
    }

    @objc private func handleDeliveryArrived(_ notification: Notification) {
        let message =
            (notification.userInfo?["notes"] as? String)
            ?? "No delivery notes were provided for this order."
        let phone =
            (notification.userInfo?["phone"] as? String)?.trimmingCharacters(
                in: .whitespacesAndNewlines
            ) ?? ""
        let alert = UIAlertController(
            title: "Delivery Notes / Gate Code",
            message: message,
            preferredStyle: .alert
        )
        if !phone.isEmpty {
            alert.addAction(
                UIAlertAction(title: "Call Customer", style: .default) { _ in
                    guard let url = URL(string: "tel://\(phone)"),
                        UIApplication.shared.canOpenURL(url)
                    else {
                        return
                    }
                    UIApplication.shared.open(url)
                }
            )
        }
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        if presentedViewController == nil {
            present(alert, animated: true)
        }
    }

}

private struct SquarespaceOrdersResponse: Codable {
    let result: [SquarespaceOrder]
}

private struct SquarespaceOrder: Codable {
    let id: String
    let orderNumber: String?
    let shippingAddress: SquarespaceAddress?
    let lineItems: [SquarespaceLineItem]?
}

private struct SquarespaceAddress: Codable {
    let firstName: String?
    let lastName: String?
    let address1: String?
    let address2: String?
    let city: String?
    let state: String?
    let postalCode: String?
    let phone: String?
}

private struct SquarespaceLineItem: Codable {
  let productName: String?
  let customizations: [SquarespaceCustomization]?
}

private struct SquarespaceCustomization: Codable {
  let label: String
  let value: String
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
