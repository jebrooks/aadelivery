# Integration Worksheet: Driver App ↔ Status Page

This document outlines what the mobile app needs to write to S3 and questions that must be answered before deploying the status page.

---

## Expected JSON Format

The mobile app should write a JSON file for each active delivery. The status page expects this schema:

```json
{
  "id": "order-uuid-here",
  "customerName": "Sarah Mitchell",
  "status": "in_transit",
  "driverLocation": {
    "lat": 38.8834,
    "lng": -77.1167,
    "timestamp": "2025-01-01T14:30:00Z",
    "heading": 90
  },
  "destination": {
    "lat": 38.8869,
    "lng": -77.0968,
    "address": "2700 Clarendon Blvd, Arlington, VA"
  },
  "deliveredAt": "2025-01-01T14:45:00Z"
}
```

### Field Reference

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `id` | string | Yes | Unique identifier for the delivery (used in tracking URL) |
| `customerName` | string | Yes | Customer's name (displayed on tracking page) |
| `status` | string | Yes | One of: `preparing`, `picked_up`, `in_transit`, `arriving`, `delivered` |
| `driverLocation.lat` | number | Yes | Driver's current latitude |
| `driverLocation.lng` | number | Yes | Driver's current longitude |
| `driverLocation.timestamp` | ISO 8601 | Yes | When this location was recorded |
| `driverLocation.heading` | number | No | Direction in degrees (0-360, 0=North). Used for driver arrow icon. |
| `destination.lat` | number | Yes | Delivery destination latitude |
| `destination.lng` | number | Yes | Delivery destination longitude |
| `destination.address` | string | Yes | Human-readable address (displayed on tracking page) |
| `deliveredAt` | ISO 8601 | No | When delivery was completed (required when status=`delivered`) |

### Status Flow

```
preparing → picked_up → in_transit → arriving → delivered
```

- **preparing**: Order being made, driver not yet dispatched. No map shown.
- **picked_up**: Driver has the order. Map shown.
- **in_transit**: Driver en route. Map shown.
- **arriving**: Driver is close. Map shown.
- **delivered**: Complete. Shows confirmation screen.

---

## Questions to Answer

Please fill in the answers below:

### S3 Configuration

1. **What is the S3 bucket name?**

   Answer: aavacawt 

2. **What AWS region is the bucket in?**

   Answer: us-east-1

3. **What should the S3 path prefix be?** (e.g., `deliveries/`, `allaboard/tracking/`, `orders/live/`)

   Current code expects: `deliveries/{id}.json`

   Example full path: `s3://{bucket}/{prefix}{id}.json`

4. **Is the bucket configured for public read access?**

   - [x] Yes, objects are publicly readable
   - [ ] No, need to configure this

   Note: The status page fetches directly from S3 via public URL. The bucket needs a policy like:
   ```json
   {
     "Version": "2012-10-17",
     "Statement": [{
       "Effect": "Allow",
       "Principal": "*",
       "Action": "s3:GetObject",
       "Resource": "arn:aws:s3:::BUCKET_NAME/PREFIX/*"
     }]
   }
   ```

5. **Is CORS configured on the bucket?** (Not required for server-side fetch, but good to have)

   - [ ] Yes
   - [x] No / Not sure

### Delivery IDs

6. **What format will delivery IDs be in?**

   - [ ] UUID (e.g., `550e8400-e29b-41d4-a716-446655440000`)
   - [x] Sequential numbers (e.g., `12345`)
   - [ ] Custom format: _______________________

   Note: IDs appear in the tracking URL: `https://yourdomain.com/track/{id}`

7. **Are there any characters in the ID that need URL encoding?**

   Answer: no

### Update Frequency

8. **How often will the mobile app update the driver's location?**

   Answer: every 10 seconds

   Note: The status page polls every 10 seconds. If updates are less frequent, we can adjust.

### Domain & Deployment

9. **What domain will the status page be hosted on?**

   - [ ] Custom domain: _______________________
   - [x] Vercel subdomain (e.g., `allaboard-tracking.vercel.app`)

10. **Do you have a Google Maps API key for production?**

    - [x] Yes
    - [ ] No, need to create one

    Note: Needs **Maps JavaScript API** and **Routes API** enabled.

---

## Checklist Before Go-Live

### Mobile App Side
- [ ] Writing JSON to S3 in the correct format
- [ ] Updating `driverLocation` at regular intervals while delivery is active
- [ ] Setting `status` appropriately as delivery progresses
- [ ] Setting `deliveredAt` when marking as delivered

### Web App Side (I'll handle these once questions are answered)
- [ ] Update S3 path prefix in code
- [ ] Configure environment variables on Vercel
- [ ] Set up custom domain (if applicable)
- [ ] Test end-to-end with real S3 data

---

## Testing

Once the mobile app is writing to S3, we can test by:

1. Create a test delivery JSON manually in S3
2. Visit `https://{domain}/track/{id}`
3. Verify map loads and shows correct location
4. Update the JSON in S3, wait 10 seconds, verify page updates

---

## Contact

Questions about this integration? Let's sync up before implementing.
