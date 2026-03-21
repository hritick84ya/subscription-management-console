# Subscription Management Console

A production-grade Salesforce LWC component system for managing 10K+ subscriber records — built for BCCL / Times of India at Wipro.

## Architecture Overview

```
subscriptionConsole (Parent — owns all state)
├── subscriptionFilters (Child — emits filter intent up via CustomEvent)
└── subscriptionDataTable (Child — receives data slice via @api, zero Apex coupling)
        ↓ row-action CustomEvent
subscriptionConsole → SubscriptionService (Apex)
                            ↓
                    SubscriptionSelector (SOQL + CRUD/FLS)
                            ↓
                    Subscription__c (SObject)
```

## Key Design Decisions

### 1. Server-Side Pagination (OFFSET-SOQL)
**Trade-off evaluated:** Client-side filter vs cursor-based vs OFFSET pagination.

**Decision:** OFFSET-SOQL pagination.

**Why:** At 10K+ rows, loading all records client-side caused heap limit violations in testing. Cursor-based pagination requires a stable sort field. OFFSET gives predictable, governor-limit-safe behaviour with standard SOQL — no custom state tracking required.

**Cost:** OFFSET degrades at very high page numbers (>50K rows). Acceptable at this org's data volume.

### 2. State Ownership in Parent
**Rule:** Parent container owns 100% of state — `filterState`, `selectedRows`, `currentPage`, `pageSize`, `totalRecords`.

Child components receive data slices via `@api`. They never call Apex directly. Intent (row actions, filter changes) travels **up** via `CustomEvent` to the parent, which decides what to do.

**Why:** Prevents stale-data bugs from multiple components independently querying the same object. Single source of truth. Easier to test.

### 3. Draft-Values Batch Upsert
Inline edits accumulate in the parent's `draftValues` array. A single **Save** dispatches one bulkified `upsert` via Apex — never per-row DML that would scatter across governor limit buckets.

### 4. CustomEvents over LMS
Components share a DOM ancestor (all inside `subscriptionConsole`). LMS is not needed and would add unnecessary complexity. `CustomEvents` with `bubbles: true` and `composed: true` are used for upward communication.

---

## Component Breakdown

### `subscriptionConsole` (Parent)
- Owns filter state, pagination state, selection state
- Calls Apex imperatively on filter/page change
- Handles all row actions dispatched from child datatable
- Manages draft-values accumulation and bulk save

### `subscriptionFilters`
- Renders filter fields (Status, Plan Type, Date Range)
- On any change, dispatches `filterchange` CustomEvent with payload
- Zero Apex coupling — purely presentational + event emitter

### `subscriptionDataTable`
- Wraps `lightning-datatable` for 10K+ row display
- Receives `data`, `columns`, `totalRecords`, `pageNumber`, `pageSize` via `@api`
- Dispatches `rowaction`, `pagechange`, `selectionchange`, `draftvalueschange` up to parent
- Never imports an Apex method

---

## Apex Layer

### `SubscriptionService`
Service layer — single entry point for all business logic. Callable from LWC, triggers, Batch, REST API without duplication.

### `SubscriptionSelector`
All SOQL lives here. Enforces `WITH SECURITY_ENFORCED` (CRUD/FLS). Returns strongly-typed results. No ad-hoc queries elsewhere.

### `SubscriptionBatchUpdate`
Handles bulk status updates dispatched from the console. Scoped + idempotent — safe to re-run.

---

## Setup & Deployment

### Prerequisites
- Salesforce DX CLI installed
- VS Code + Salesforce Extension Pack
- A Salesforce org (Developer Edition or Sandbox)

### Steps

```bash
# 1. Clone the repository
git clone https://github.com/hritick84ya/subscription-management-console.git
cd subscription-management-console

# 2. Authorise your org
sf org login web --alias my-org

# 3. Deploy the custom object + fields first
sf project deploy start --source-dir force-app/main/default/objects

# 4. Deploy Apex classes
sf project deploy start --source-dir force-app/main/default/classes

# 5. Deploy LWC components
sf project deploy start --source-dir force-app/main/default/lwc

# 6. (Optional) Deploy everything at once
sf project deploy start --source-dir force-app

# 7. Add the component to a Lightning App Page or Record Page
#    Component name: subscriptionConsole
```

### Running Tests

```bash
# Run all Apex tests
sf apex run test --test-level RunLocalTests --output-dir test-results --result-format human

# Run specific test class
sf apex run test --class-names SubscriptionServiceTest --result-format human
```

---

## File Structure

```
subscription-management-console/
├── force-app/main/default/
│   ├── lwc/
│   │   ├── subscriptionConsole/          # Parent container
│   │   │   ├── subscriptionConsole.html
│   │   │   ├── subscriptionConsole.js
│   │   │   ├── subscriptionConsole.css
│   │   │   └── subscriptionConsole.js-meta.xml
│   │   ├── subscriptionFilters/          # Filter bar child
│   │   │   ├── subscriptionFilters.html
│   │   │   ├── subscriptionFilters.js
│   │   │   ├── subscriptionFilters.css
│   │   │   └── subscriptionFilters.js-meta.xml
│   │   └── subscriptionDataTable/        # Datatable child
│   │       ├── subscriptionDataTable.html
│   │       ├── subscriptionDataTable.js
│   │       ├── subscriptionDataTable.css
│   │       └── subscriptionDataTable.js-meta.xml
│   ├── classes/
│   │   ├── SubscriptionService.cls
│   │   ├── SubscriptionService.cls-meta.xml
│   │   ├── SubscriptionSelector.cls
│   │   ├── SubscriptionSelector.cls-meta.xml
│   │   ├── SubscriptionBatchUpdate.cls
│   │   ├── SubscriptionBatchUpdate.cls-meta.xml
│   │   ├── SubscriptionServiceTest.cls
│   │   └── SubscriptionServiceTest.cls-meta.xml
│   └── objects/
│       └── Subscription__c/
│           ├── Subscription__c.object-meta.xml
│           └── fields/
│               ├── Status__c.field-meta.xml
│               ├── PlanType__c.field-meta.xml
│               ├── StartDate__c.field-meta.xml
│               ├── EndDate__c.field-meta.xml
│               └── SubscriberId__c.field-meta.xml
├── scripts/
│   └── setup.sh
├── .github/workflows/
│   └── deploy.yml
├── .gitignore
├── sfdx-project.json
└── README.md
```

---

## Author

**Hritick Chourasia** — Salesforce Developer  
[GitHub](https://github.com/hritick84ya) · [LinkedIn](https://www.linkedin.com/in/hritick-chourasia/) · [Trailhead](https://www.salesforce.com/trailblazer/hritickchourasia)
