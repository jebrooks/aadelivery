import CoreLocation

struct CustomerItem {
  let id: String
  let orderNumber: String
  let customerName: String
  let customerPhone: String?
  let productNames: [String]
  let title: String           // display text
  let fullAddress: String     // optional
  let coordinate: CLLocationCoordinate2D
  let deliveryInstructions: String
  let orderDate: String
  let orderDateRaw: String
  let deliveryDate: String
  let deliveryTime: String
  let fulfillmentStatus: String
}
