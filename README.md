# BookSpace — Workspace Booking & Live FX Portal

BookSpace is a Salesforce DX application (Lightning Web Components, Apex, Custom Objects, Remote Site Settings, and Least-Privilege Permission Set) built for **Salesforce Experience Cloud (Public Guest Access)**. Visitors can browse commercial workspaces, view real-time USD/IDR/SGD conversion rates from the Frankfurter FX API, pick hourly availability slots without seeing other guests' PII, apply promotional codes validated server-side, and manage or cancel reservations with their Booking Code and Access PIN.

---

## Architecture & Component Overview

```text
force-app/main/default/
├── classes/
│   ├── BookSpaceController.cls        # @AuraEnabled controller exposing portal actions
│   ├── BookSpaceService.cls           # Domain validation, live FX callout, seeding, server pricing
│   └── BookSpaceControllerTest.cls    # Apex unit & integration tests (HttpCalloutMock + Assert.*)
├── lwc/
│   ├── bookSpaceApp/                  # Experience Cloud root shell (FX header, tabs, filters, toasts)
│   ├── spaceCard/                     # Category-themed workspace card with live converted pricing
│   ├── bookingModal/                  # Accessible reservation dialog with interactive slot picker
│   ├── myBookingPanel/                # Self-service Booking Code + Access PIN lookup & cancellation
│   └── bookSpaceUtils/                # Shared currency conversion, formatting, and error helpers
├── objects/
│   ├── Booking_Space__c/              # Workspace catalog records
│   ├── Space_Reservation__c/          # Confirmed/Cancelled reservation records (RES-{0000})
│   └── Promo_Rule__c/                 # Active promo rules (e.g., LAUNCH20 -> 20% off)
├── permissionsets/
│   └── BookSpace_Guest_Access.permissionset-meta.xml
└── remoteSiteSettings/
    └── FrankfurterFXAPI.remoteSite-meta.xml
```

---

## Data Model

### `Booking_Space__c`
| Field API Name | Type | Notes |
| --- | --- | --- |
| `Name` | Text | Workspace display name |
| `Space_Code__c` | Text (40, Unique, External ID) | Unique catalog identifier (e.g., `WS-MR-01`) |
| `Category__c` | Picklist | `Meeting Room`, `Private Office`, `Event Hall` |
| `Capacity__c` | Number (4, 0) | Maximum seating capacity |
| `Hourly_Rate_USD__c` | Number (10, 2) | Base hourly rate in USD |
| `Amenities__c` | Text (255) | Comma-separated amenity tags |
| `Floor_Label__c` | Text (50) | Floor and building wing badge |
| `Is_Active__c` | Checkbox | Active catalog flag (default `true`) |

### `Space_Reservation__c`
| Field API Name | Type | Notes |
| --- | --- | --- |
| `Name` | AutoNumber (`RES-{0000}`) | System reservation reference |
| `Space__c` | Lookup (`Booking_Space__c`) | Reserved workspace |
| `Booking_Code__c` | Text (20, Unique, External ID) | Generated lookup key (`BK-XXXXXX`) |
| `Access_Pin__c` | Text (6) | Random 6-digit guest verification PIN |
| `Guest_Name__c` | Text (100) | Primary guest name |
| `Guest_Email__c` | Email | Primary guest email |
| `Start_Time__c` | DateTime | Reservation start timestamp (UTC) |
| `End_Time__c` | DateTime | Reservation end timestamp (UTC) |
| `Promo_Code__c` | Text (30) | Applied promo code (if any) |
| `Total_USD__c` | Number (10, 2) | Server-calculated total in USD |
| `Currency_Used__c` | Text (10) | Display currency (`USD`, `IDR`, or `SGD`) |
| `Status__c` | Picklist | `Confirmed`, `Cancelled` |

### `Promo_Rule__c`
| Field API Name | Type | Notes |
| --- | --- | --- |
| `Name` | Text | Promo rule display name |
| `Code__c` | Text (30, Unique, External ID) | Uppercase promo code (e.g., `LAUNCH20`) |
| `Discount_Percent__c` | Number (5, 2) | Percentage discount (`20.00` for 20%) |
| `Is_Active__c` | Checkbox | Active flag |

---

## Security & Experience Cloud Guest User Design

1. **Zero-PII Availability Queries:** `getBookedSlots` returns only `{ startTime, endTime }` for `Confirmed` reservations. Guest names, emails, Booking Codes, and Access PINs are never exposed to unauthenticated visitors.
2. **Server-Side Authoritative Pricing:** Client-submitted totals are never accepted. `createReservation` locks the parent `Booking_Space__c` row (`FOR UPDATE`), checks overlapping `Confirmed` bookings atomically, computes hours and `Total_USD__c` from `Booking_Space__c.Hourly_Rate_USD__c`, and validates `Promo_Rule__c` exclusively on the server.
3. **Dual-Factor Guest Self-Service:** `lookupReservation` and `cancelReservation` require both `Booking_Code__c` and `Access_Pin__c` to match before returning details or transitioning `Status__c` to `Cancelled`.
4. **Least-Privilege Guest Permission Set (`BookSpace_Guest_Access`):** Grants `Read` on `Booking_Space__c` and `Promo_Rule__c`, `Read` + `Create` (no `Edit`/`Delete`) on `Space_Reservation__c`, and Apex access to `BookSpaceController`.

---

## Deployment & Experience Cloud Guest Setup

### 1. Deploy Metadata to Target Org
```bash
sf project deploy start --source-dir force-app --target-org <org-alias>
```

### 2. Verify Remote Site Setting
Confirm **Setup → Remote Site Settings → `FrankfurterFXAPI`** (`https://api.frankfurter.app`) is **Active**.
*(Because FX callouts are performed server-side in Apex, no browser CSP Trusted Site entry is required for Frankfurter unless you also call external domains directly from LWC.)*

### 3. Configure Experience Cloud Site (Public Access)
1. Open **Setup → Digital Experiences → All Sites → Builder** for your Experience Cloud site.
2. Under **Settings → General**, enable **Public can access the site**.
3. Drag **BookSpace Portal** (`c-book-space-app`) onto a public Experience Cloud page and **Publish** the site.
4. Click the **Guest User Profile** link under **Settings → General**:
   - Assign the **`BookSpace Guest Access`** (`BookSpace_Guest_Access`) Permission Set to the Guest User (via **Setup → Users → [Site Guest User] → Permission Set Assignments**), **or** verify the Guest User Profile includes `BookSpaceController` Apex class access and the object/field permissions defined in `BookSpace_Guest_Access`.
5. **Verify Sharing Settings (Setup → Sharing Settings):**
   - `Booking_Space__c` Default External Access: `Public Read Only` (or create a Guest User Sharing Rule granting Read access where `Is_Active__c = true`).
   - `Promo_Rule__c` Default External Access: `Public Read Only` (or Guest User Sharing Rule where `Is_Active__c = true`).
   - `Space_Reservation__c` Default External Access: **Private** (ensuring guests can never browse other visitors' reservation records directly).

---

## Verification & Testing

### Run Apex Tests
```bash
sf apex run test --tests BookSpaceControllerTest --result-format human --code-coverage --wait 10 --target-org <org-alias>
```

### Run LWC Jest Unit Tests
```bash
npm install
npm run test:unit
```

---

## Incognito Smoke-Test Checklist

Open your published Experience Cloud Site URL in a fresh **Incognito / Private** browser window (unauthenticated Guest User):

- [ ] **Auto-Seed & Live FX:** On first load, 6 workspaces render across `Meeting Room`, `Private Office`, and `Event Hall`, and the header badge shows `Live FX • 1 USD = ... IDR / ... SGD`.
- [ ] **Currency Switching:** Toggling `USD` → `IDR` → `SGD` updates all workspace card hourly rates immediately.
- [ ] **Category & Capacity Filters:** Filtering by category and minimum capacity updates the grid; selecting an impossible combination renders the empty state with a working `Reset Filters` button.
- [ ] **Slot Availability & Privacy:** Clicking `Check Availability & Book` on `Orion Boardroom` loads today's slots, visibly marks occupied slots as `Booked` (disabled), and exposes no guest PII in network responses.
- [ ] **Promo & Booking Confirmation:** Selecting contiguous available hours, entering Guest Name & Email, applying `LAUNCH20` (20% discount), and confirming generates a unique `BK-XXXXXX` Booking Code and 6-digit Access PIN with working `Copy Code` / `Copy PIN` buttons.
- [ ] **Double-Booking Guard:** Re-opening the same room and date shows the newly booked hours marked `Booked`.
- [ ] **Self-Service Lookup & Cancellation:** Switching to `My Booking`, entering an invalid PIN is rejected; entering the valid `Booking Code` + `Access PIN` loads the reservation, and clicking `Cancel Reservation` → `Confirm Cancellation` updates status to `Cancelled` and frees the time slot.
