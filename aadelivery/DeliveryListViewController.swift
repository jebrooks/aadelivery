import CoreLocation
import UIKit

final class DeliveryListViewController: UITableViewController {

    private enum OrderFilter {
        case recent
        case pending
    }

    private var allItems: [CustomerItem] = []
    private var displayedItems: [CustomerItem] = []
    private var filterMode: OrderFilter = .recent
    private weak var recentButton: UIButton?
    private weak var pendingButton: UIButton?
    private var lastSelectedItem: CustomerItem?
    private let ordersURL = URL(
        string: "https://api.squarespace.com/1.0/commerce/orders"
    )!

    override func viewDidLoad() {
        super.viewDidLoad()
        title = nil
        navigationItem.titleView = nil
        navigationItem.leftBarButtonItem = nil
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Resume Nav",
            style: .plain,
            target: self,
            action: #selector(resumeNavigation)
        )
        navigationItem.rightBarButtonItem?.isEnabled = false
        tableView.tableHeaderView = makeHeaderView()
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
            let mappedItems = try await buildCustomerItems(from: orders)
            //let testItem = await buildTestItem()
            await MainActor.run {
                mappedItems.forEach { item in
                    print("Order list item: #\(item.orderNumber) — \(item.customerName)")
                }
                //self.allItems = [testItem] + mappedItems
                self.allItems = mappedItems
                self.sortItemsByDeliveryDate()
                self.applyFilter()
            }
        } catch {
            print("Failed to load orders: \(error)")
        }
    }

    @objc private func showRecent() {
        filterMode = .recent
        updateFilterButtons()
        Task { await loadOrders() }
    }

    @objc private func showPending() {
        filterMode = .pending
        updateFilterButtons()
        Task { await loadOrders() }
    }

    private func makeHeaderView() -> UIView {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 64))

        let recent = UIButton(type: .system)
        recent.setTitle("All Recent", for: .normal)
        recent.titleLabel?.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        recent.addTarget(self, action: #selector(showRecent), for: .touchUpInside)

        let pending = UIButton(type: .system)
        pending.setTitle("Pending", for: .normal)
        pending.titleLabel?.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        pending.addTarget(self, action: #selector(showPending), for: .touchUpInside)

        recentButton = recent
        pendingButton = pending
        updateFilterButtons()

        let buttonsStack = UIStackView(arrangedSubviews: [recent, pending])
        buttonsStack.axis = .horizontal
        buttonsStack.spacing = 16
        buttonsStack.distribution = .fillEqually

        let stack = UIStackView(arrangedSubviews: [buttonsStack])
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8)
        ])

        return container
    }

    private func updateFilterButtons() {
        let isRecent = filterMode == .recent
        recentButton?.setTitleColor(isRecent ? .white : .systemBlue, for: .normal)
        pendingButton?.setTitleColor(isRecent ? .systemBlue : .white, for: .normal)
        recentButton?.backgroundColor = isRecent ? .systemBlue : .clear
        pendingButton?.backgroundColor = isRecent ? .clear : .systemBlue
        recentButton?.layer.cornerRadius = 6
        pendingButton?.layer.cornerRadius = 6
    }

    private func applyFilter() {
        switch filterMode {
        case .pending:
            displayedItems = allItems.filter {
                let isPending = $0.fulfillmentStatus.uppercased() == "PENDING"
                if !isPending, $0.orderNumber == "37" {
                    print(
                        "Filtered order #\($0.orderNumber): status=\($0.fulfillmentStatus)"
                    )
                }
                return isPending
            }
        case .recent:
            let threshold = Calendar.current.date(byAdding: .month, value: -2, to: Date()) ?? Date()
            displayedItems = allItems.filter { item in
                guard let date = deliveryDateValue(for: item) else { return true }
                if date < threshold, item.orderNumber == "37" {
                    print(
                        "Filtered order #\(item.orderNumber): delivery date \(date) is before recent threshold \(threshold)"
                    )
                }
                return date >= threshold
            }
        }
        tableView.reloadData()
    }

    private func sortItemsByDeliveryDate() {
        allItems.sort { lhs, rhs in
            let left = deliveryDateValue(for: lhs) ?? orderDateValue(for: lhs)
            let right = deliveryDateValue(for: rhs) ?? orderDateValue(for: rhs)
            switch (left, right) {
            case let (l?, r?):
                return l > r
            case (nil, _?):
                return false
            case (_?, nil):
                return true
            default:
                return false
            }
        }
    }

    private func deliveryDateValue(for item: CustomerItem) -> Date? {
        let trimmed = item.deliveryDate.trimmingCharacters(in: .whitespacesAndNewlines)
        return parsePreferredDate(trimmed)
    }

    private func orderDateValue(for item: CustomerItem) -> Date? {
        let trimmed = item.orderDateRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFormatter.date(from: trimmed) {
            return date
        }

        let basicISOFormatter = ISO8601DateFormatter()
        return basicISOFormatter.date(from: trimmed)
    }



    private var squarespaceToken: String? {
        if let secret = SecretsStore.value(forKey: "SquarespaceAPIToken") {
            return secret
        }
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


    private func buildCustomerItems(from orders: [SquarespaceOrder])
        async throws -> [CustomerItem]
    {
        var results: [CustomerItem] = []

        for order in orders {
            let orderNumber = order.orderNumber ?? order.id
            guard let shipping = order.shippingAddress else {
                print("Skipping order #\(orderNumber): missing shipping address")
                continue
            }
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

            let orderId = order.id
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
            let deliveryTime =
                [deliveryDate, deliveryWindow].compactMap { $0 }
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
                    id: orderId,
                    orderNumber: orderNumber,
                    customerName: customerName,
                    customerPhone: phone?.isEmpty == false ? phone : nil,
                    productNames: productNames,
                    title: title,
                    fullAddress: address,
                    coordinate: coordinate,
                    deliveryInstructions: deliveryNotes,
                    orderDate: formattedOrderDate(from: order),
                    orderDateRaw: order.createdOn ?? "",
                    deliveryDate: deliveryDate ?? "",
                    deliveryTime: deliveryTime,
                    fulfillmentStatus: order.fulfillmentStatus ?? "UNKNOWN"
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
            orderNumber: "test-1",
            customerName: "Test Customer",
            customerPhone: "7034030897",
            productNames: ["Test Product"],
            title: "Test Address",
            fullAddress: address,
            coordinate: coordinate,
            deliveryInstructions: "this is a test!",
            orderDate: "Unknown",
            orderDateRaw: "",
            deliveryDate: "",
            deliveryTime: "",
            fulfillmentStatus: "PENDING"
        )
    }

    private func filterOrdersByPreferredDate(_ orders: [SquarespaceOrder])
        -> [SquarespaceOrder]
    {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        var undatedOrders: [SquarespaceOrder] = []
        let datedOrders: [(SquarespaceOrder, Date)] = orders.compactMap {
            order in
            guard let preferredDate = preferredDeliveryDate(for: order) else {
                undatedOrders.append(order)
                return nil
            }
            return (order, calendar.startOfDay(for: preferredDate))
        }

        guard !datedOrders.isEmpty else { return orders }

        let futureOrders = datedOrders.filter { $0.1 > today }.map { $0.0 }
        let nonFutureDates = datedOrders.map { $0.1 }.filter { $0 <= today }
        let latestNonFutureDate = nonFutureDates.max()
        let latestNonFutureOrders = latestNonFutureDate.map { date in
            datedOrders.filter { calendar.isDate($0.1, inSameDayAs: date) }
                .map { $0.0 }
        } ?? []

        if !futureOrders.isEmpty || !latestNonFutureOrders.isEmpty {
            return latestNonFutureOrders + futureOrders + undatedOrders
        }

        return orders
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

    private func formattedOrderDate(from order: SquarespaceOrder) -> String {
        guard let raw = order.createdOn?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else {
            return "Unknown"
        }

        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.timeZone = TimeZone.current
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFormatter.date(from: raw) {
            return formatter.string(from: date)
        }

        let basicISOFormatter = ISO8601DateFormatter()
        if let date = basicISOFormatter.date(from: raw) {
            return formatter.string(from: date)
        }

        return raw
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
        displayedItems.count
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: "cell",
            for: indexPath
        )
        let item = displayedItems[indexPath.row]
        var content = cell.defaultContentConfiguration()
        let statusText = item.fulfillmentStatus.uppercased()
        let titleParts = ["#\(item.orderNumber)", statusText, item.customerName]
        content.text = titleParts.joined(separator: " — ")
        let productLine =
            item.productNames.isEmpty
            ? nil : item.productNames.joined(separator: "; ")
        let deliveryLine = item.deliveryTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let deliveryDateLine = deliveryLine.isEmpty ? nil : "Delivery Date: \(deliveryLine)"
        let orderDateValue = item.orderDate.trimmingCharacters(in: .whitespacesAndNewlines)
        let orderDateLine = "Order Date: \(orderDateValue.isEmpty ? "Unknown" : orderDateValue)"
        let secondaryLines =
            [orderDateLine, deliveryDateLine, productLine, item.fullAddress]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        content.secondaryText = secondaryLines.joined(separator: "\n")
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.accessoryType = statusText == "PENDING" ? .disclosureIndicator : .none
        return cell
    }

    override func tableView(
        _ tableView: UITableView,
        didSelectRowAt indexPath: IndexPath
    ) {
        tableView.deselectRow(at: indexPath, animated: true)

        let item = displayedItems[indexPath.row]
        if item.fulfillmentStatus.uppercased() != "PENDING" {
            return
        }
        let confirmVC = ConfirmDeliveryViewController(
            item: item,
            onConfirm: { [weak self] phoneText, addressText in
                guard let self else { return }
                let updatedPhone = phoneText?.isEmpty == false ? phoneText : nil
                let updatedAddress =
                    addressText?.isEmpty == false ? addressText! : item.fullAddress
                let addressChanged = updatedAddress != item.fullAddress
                let updatedCoordinate =
                    addressChanged
                    ? CLLocationCoordinate2D(latitude: 0, longitude: 0)
                    : item.coordinate
                let updatedItem = CustomerItem(
                    id: item.id,
                    orderNumber: item.orderNumber,
                    customerName: item.customerName,
                    customerPhone: updatedPhone,
                    productNames: item.productNames,
                    title: item.title,
                    fullAddress: updatedAddress,
                    coordinate: updatedCoordinate,
                    deliveryInstructions: item.deliveryInstructions,
                    orderDate: item.orderDate,
                    orderDateRaw: item.orderDateRaw,
                    deliveryDate: item.deliveryDate,
                    deliveryTime: item.deliveryTime,
                    fulfillmentStatus: item.fulfillmentStatus
                )
                if updatedPhone == nil {
                    self.presentMissingPhoneAlert(for: updatedItem)
                } else {
                    self.proceedToNavigation(with: updatedItem)
                }
                Task {
                    await SquarespaceClient.createFulfillment(orderId: item.id)
                }
            },
            onCancel: { }
        )
        confirmVC.modalPresentationStyle = .overFullScreen
        present(confirmVC, animated: true)
    }

    @objc private func resumeNavigation() {
        guard let item = lastSelectedItem else { return }
        let navVC = NavViewController(customerItem: item, suppressTransactionalActions: true)
        navVC.modalPresentationStyle = .overFullScreen
        if let navigationController {
            navigationController.pushViewController(navVC, animated: true)
        } else {
            present(navVC, animated: true)
        }
    }

    private func proceedToNavigation(with item: CustomerItem) {
        lastSelectedItem = item
        navigationItem.rightBarButtonItem?.isEnabled = true
        let navVC = NavViewController(customerItem: item)
        navVC.modalPresentationStyle = .overFullScreen
        if let navigationController {
            navigationController.pushViewController(navVC, animated: true)
        } else {
            present(navVC, animated: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            navVC.requestStartSMS()
        }
    }

    private func presentMissingPhoneAlert(for item: CustomerItem) {
        let message =
            "No customer phone number is available for this order. You can still continue, " +
            "but SMS updates will not be sent."
        let alert = UIAlertController(
            title: "Missing Phone Number",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Continue", style: .default) { [weak self] _ in
            self?.proceedToNavigation(with: item)
        })
        present(alert, animated: true)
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
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            Task { await self?.loadOrders() }
        })
        if presentedViewController == nil {
            present(alert, animated: true)
        }
    }

}

private final class ConfirmDeliveryViewController: UIViewController {
    private let item: CustomerItem
    private let onConfirm: (String?, String?) -> Void
    private let onCancel: () -> Void
    private weak var phoneField: UITextField?
    private weak var addressField: UITextField?

    init(
        item: CustomerItem,
        onConfirm: @escaping (String?, String?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.item = item
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
        modalTransitionStyle = .crossDissolve
        modalPresentationStyle = .overFullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.4)

        let container = UIView()
        container.backgroundColor = .systemBackground
        container.layer.cornerRadius = 12
        container.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = UILabel()
        titleLabel.text = "Confirm"
        titleLabel.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let messageLabel = UILabel()
        messageLabel.text = "Update the phone or address if needed."
        messageLabel.font = UIFont.systemFont(ofSize: 14)
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 0
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        let phoneField = UITextField()
        phoneField.borderStyle = .roundedRect
        phoneField.placeholder = "Customer phone"
        phoneField.keyboardType = .phonePad
        phoneField.text = item.customerPhone ?? ""
        phoneField.translatesAutoresizingMaskIntoConstraints = false
        self.phoneField = phoneField

        let addressField = UITextField()
        addressField.borderStyle = .roundedRect
        addressField.placeholder = "Delivery address"
        addressField.text = item.fullAddress
        addressField.translatesAutoresizingMaskIntoConstraints = false
        self.addressField = addressField

        let cancelButton = UIButton(type: .system)
        cancelButton.setTitle("Cancel", for: .normal)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        let continueButton = UIButton(type: .system)
        continueButton.setTitle("Continue", for: .normal)
        continueButton.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        continueButton.translatesAutoresizingMaskIntoConstraints = false

        let buttonStack = UIStackView(arrangedSubviews: [cancelButton, continueButton])
        buttonStack.axis = .horizontal
        buttonStack.distribution = .fillEqually
        buttonStack.spacing = 12
        buttonStack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(titleLabel)
        container.addSubview(messageLabel)
        container.addSubview(phoneField)
        container.addSubview(addressField)
        container.addSubview(buttonStack)
        view.addSubview(container)

        NSLayoutConstraint.activate([
            container.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),

            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            messageLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            messageLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            messageLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            phoneField.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 12),
            phoneField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            phoneField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            addressField.topAnchor.constraint(equalTo: phoneField.bottomAnchor, constant: 8),
            addressField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            addressField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            buttonStack.topAnchor.constraint(equalTo: addressField.bottomAnchor, constant: 16),
            buttonStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            buttonStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            buttonStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            buttonStack.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    @objc private func confirmTapped() {
        let phoneText = phoneField?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let addressText = addressField?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        dismiss(animated: true) { [onConfirm] in
            onConfirm(phoneText, addressText)
        }
    }

    @objc private func cancelTapped() {
        dismiss(animated: true) { [onCancel] in
            onCancel()
        }
    }
}

private struct SquarespaceOrdersResponse: Codable {
    let result: [SquarespaceOrder]
}

private struct SquarespaceOrder: Codable {
  let id: String
  let orderNumber: String?
  let createdOn: String?
  let shippingAddress: SquarespaceAddress?
  let lineItems: [SquarespaceLineItem]?
  let fulfillmentStatus: String?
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
