# DP-9 Development Simulation Assumptions

This implementation is a Dev simulation on the `pinewick-sfdx-scaffold` branch. It is not confirmation of Pinewick's production/full-sandbox schema, storefront runtime, account sharing, or live integrations.

- Buyers enter serial numbers. No ERP shipment-serial lookup is implemented; the Case records `Buyer-entered` provenance. Use an approved serial source only after its matching and access path are verified.
- Purchase date is optional and means the buyer-entered date shown on the receipt. Date placed in service and serial are required. No chronology or warranty-period eligibility rule is invented.
- Warranty submissions use the source warranty Case and its unique `Warranty_Submission_Key__c` marker, with an eligibility-review flag. They do not set `Case.Type = Warranty` because that value is not supported in the connected Dev org. No approved eligibility policy was available to automate a pass/fail decision; staff review is required. Warranty submission never creates an ordinary return.
- When an order context is provided, the server checks that the running buyer's Contact belongs to the order's Account and validates the optional OrderItem against that Order. The simulation uses standard `Order` / `OrderItem` references and stores order and item numbers; the customer OMS mapping to `OrderSummary` / `OrderItemSummary` remains unverified.
- Three `DEV SIM` manufacturer configurations provide distinct generic CSV header orders from persisted Case values. They are placeholders, not actual manufacturer names, templates, or approved columns. Replace them with Pinewick's approved roster and exact templates before customer use. CSV is prepared for staff download only; no manufacturer email or portal call is made.
- Photo input accepts JPEG/PNG and is linked to the Case in the same transaction. Size and retention requirements remain open.
- Buyer and staff permission sets are source-controlled but unassigned. The Dev org had no active Contact-linked users or Case records for an access-matrix test; Case sharing and external-user visibility remain unverified. No Experience Cloud site exists in Dev, so the LWC is exposed as a community-page component but is not installed or runtime-validated against a site.

## DP-10 development simulation

- DP-10 continues using the upstream warranty Case marked by `Warranty_Submission_Key__c`; it does not set or depend on `Case.Type = Warranty`. The source order and line numbers remain attached to each Case.
- Claim submission/progress/decision codes and the three manufacturer CSV layouts are `DEV SIM` records only. The roster, exact templates, and Pinewick-approved buyer labels are not in the project inputs; replace the simulation metadata before any customer-facing deployment.
- The staff LWC provides a claim queue and record editor. `Manage_Warranty_Claim_Follow_Up` gates writes; the Apex class remains `with sharing`, verifies Case visibility in `USER_MODE`, and uses system-mode DML only for the specific follow-up fields. The permission set does not grant broad Case edit or new field-level access.
- CSV preparation uses the stored claim values and configuration order, validates each configured required field, and records prepared-at/by only after a complete export. It returns a download payload; it does not send email or call a manufacturer endpoint.
- The buyer LWC exposes only the mapped progress and decision labels from an account-scoped DTO. The Dev org has no Experience Cloud site, so the component is reusable and previewable but no live storefront placement, identity path, site runtime, or buyer sharing behavior is verified here.
