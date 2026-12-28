# DP-2 Dev Simulation Assumptions and Field Mapping

This implementation is a Dev-only capstone simulation on the Salesforce `Order` / `OrderItem` model used by DP-1. It is not verified Pinewick OMS, storefront, or ERP integration. The connected Dev org does not expose the Pinewick OMS fields or an Experience Cloud site; the Pinewick Org Fact Sheet is training material and not live-org evidence.

## Working policy assumptions

- A non-blanket return is eligible through day 30 inclusive, measured from the line ship date. Negative/future dates and missing dates are unresolved or ineligible as coded; order effective date is not substituted.
- The 90-day exception applies only when the order's explicit `Return_Order_Type__c` is `BLANKET`; the line's `Release_Ship_Date__c` is the anchor and day 90 is inclusive. Account identity or blanket-customer status never qualifies an order.
- `Category_Code__c` is a line-level simulation of the Org Fact Sheet's ERP-fed `OrderItemSummary.Category_Code__c`. The exercise mappings are `CTL` (cut-to-length), `HOS` (hose), `SPO` (special order), `FST` (ordinary fittings), `PWR` (power tools), `SAF` (safety gear), and `CHM` (Hazmat/chemicals). Blank or unmapped codes fail closed as unresolved. These mappings are simulation assumptions, not Pinewick-approved production mappings.
- `Product2.Hazmat__c` is a second trusted signal. Either `CHM` or this flag triggers Hazmat handling. A Hazmat line is eligible only when the buyer account has a home branch and that branch accepts Hazmat drop-off; the only displayed method/destination is that home branch. Missing/non-accepting branch data is unresolved. No shipping label, any-branch option, or transfer is offered.
- `Return_Condition__c` is per-order-line simulation data. `OPENED_SAFETY_GEAR`, `USED_POWER_TOOL`, or `DEFECTIVE` routes to warranty. Missing/unknown condition fails closed; `NEW` is the ordinary condition.
- When rules overlap, the simulation assumes warranty routing first, then non-returnable category blocking, then order/date validation, followed by Hazmat destination rules for an otherwise-in-window line. Pinewick must confirm this precedence before production use.
- Ineligible, warranty-routed, and unresolved lines cannot be submitted as ordinary return lines. The server re-queries trusted source data and repeats the evaluation before creating any DP-1 tracking records.

## Simulation fields added

- `Order.Return_Order_Type__c`: `STANDARD`, `BLANKET`, or `UNKNOWN` classification; blank fails closed.
- `OrderItem.Ship_Date__c`, `Release_Ship_Date__c`, `Category_Code__c`, `Return_Condition__c`.
- `Product2.Hazmat__c`.
- `Account.Home_Branch__c` lookup to simulation `Branch__c`; `Branch__c.Accepts_Hazmat_Dropoff__c`.

## Data-population and concurrency limits

- No Dev order or simulation records are seeded by this change. Automated tests use synthetic fixtures. Until an authorized admin or data-loading process populates the new fields on Dev records, lines with missing data remain unresolved and cannot be submitted as ordinary returns. The buyer permission set is read-only for these policy inputs; this change does not add admin layouts, a maintenance UI, or an ERP feed.
- Submission re-queries eligibility inputs immediately before creating tracking records, but does not lock the source line, order, product, account, or branch rows against a simultaneous administrator or integration update. The revalidation protects against stale client data and earlier source edits; transaction-level serialization of concurrent source changes is not claimed.

These fields and category values are added only to support the Dev simulation and must be remapped/validated before any Pinewick target-org deployment. No deployment is authorized by this document.
