# Architecture — Subscription Management Console

> **Author:** Hritick Chourasia · Salesforce Developer  
> **Client:** BCCL / Times of India · Wipro Technologies  
> **Stack:** LWC · Apex · SOQL · Batch Apex · lightning-datatable

---

## Component Hierarchy

```
subscriptionConsole  (Parent — owns ALL state)
│
├── subscriptionFilters         (Child — filter bar)
│   └── Dispatches: filterchange CustomEvent
│
└── subscriptionDataTable       (Child — datatable + pagination)
    └── Dispatches: rowaction · selectionchange · draftvalueschange · pagechange
                        ↓
            subscriptionConsole handles all events
                        ↓
            SubscriptionService  (Apex — single entry point)
                        ↓
            SubscriptionSelector (Apex — all SOQL, CRUD/FLS enforced)
                        ↓
            Subscription__c      (SObject)
```

---

## Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────┐
│                    subscriptionConsole (Parent)                  │
│                                                                  │
│  State owned here:                                               │
│  • filterState      • currentPage    • totalRecords              │
│  • selectedRows     • draftValues    • isLoading                 │
│                                                                  │
│  ┌──────────────────────────┐   ┌───────────────────────────┐   │
│  │   subscriptionFilters    │   │  subscriptionDataTable    │   │
│  │                          │   │                           │   │
│  │  Status    ▼             │   │  ┌─────────────────────┐  │   │
│  │  Plan Type ▼             │   │  │ lightning-datatable  │  │   │
│  │  Date From [    ]        │   │  │   10K+ rows          │  │   │
│  │  Date To   [    ]        │   │  │   inline edit        │  │   │
│  │  Search    [    ]        │   │  │   row actions        │  │   │
│  │  [Clear]                 │   │  └─────────────────────┘  │   │
│  │                          │   │                           │   │
│  │  ── filterchange ──────► │   │  ◄── data (via @api) ──   │   │
│  └──────────────────────────┘   │                           │   │
│                                  │  ── rowaction ──────────► │   │
│                                  │  ── selectionchange ────► │   │
│                                  │  ── draftvalueschange ──► │   │
│                                  │  ── pagechange ─────────► │   │
│                                  └───────────────────────────┘   │
└──────────────────┬──────────────────────────────────────────────┘
                   │ Imperative Apex calls
                   ▼
┌─────────────────────────────────────────────────────────────────┐
│                    SubscriptionService (Apex)                    │
│                                                                  │
│  getSubscriptions(filterState, pageSize, offset)                 │
│  saveSubscriptions(records)          ← draft-values bulk upsert  │
│  bulkUpdateStatus(recordIds, status) ← row action + bulk action  │
└──────────────────┬──────────────────────────────────────────────┘
                   │
                   ▼
┌─────────────────────────────────────────────────────────────────┐
│                  SubscriptionSelector (Apex)                     │
│                                                                  │
│  getPage(criteria, pageSize, offset)  WITH SECURITY_ENFORCED     │
│  getCount(criteria)                   WITH SECURITY_ENFORCED     │
│  getByIds(recordIds)                  WITH SECURITY_ENFORCED     │
│                                                                  │
│  All SOQL lives here. No ad-hoc queries anywhere else.           │
└──────────────────┬──────────────────────────────────────────────┘
                   │
                   ▼
┌─────────────────────────────────────────────────────────────────┐
│                     Subscription__c                              │
│                                                                  │
│  SubscriberId__c  │  Status__c   │  PlanType__c                  │
│  StartDate__c     │  EndDate__c  │  Name (AutoNumber)            │
└─────────────────────────────────────────────────────────────────┘
```

---

## Key Design Decisions

### 1. State Ownership — Parent Only

**Rule:** `subscriptionConsole` owns 100% of state. Children hold zero business state.

| What | Where |
|------|-------|
| Filter values | Parent `filterState` object |
| Current page | Parent `currentPage` integer |
| Selected rows | Parent `selectedRows` array |
| Draft edits | Parent `draftValues` array |
| Loading flag | Parent `isLoading` boolean |

Children receive slices via `@api`. Intent travels **up** via `CustomEvent`. Parent decides what to do with it.

**Why:** Prevents stale-data bugs from multiple components independently querying the same object. One source of truth. Simpler to test — parent logic tested independently of any rendering.

---

### 2. OFFSET-SOQL Pagination

**Options evaluated:**

| Approach | Verdict |
|----------|---------|
| Client-side filter (load all) | ❌ Heap limit violation at 10K+ rows in profiling |
| Cursor-based pagination | ❌ Requires stable unique sort field; adds state complexity |
| OFFSET-SOQL | ✅ Chosen — predictable, governor-limit-safe at this volume |

**Trade-off acknowledged:** OFFSET degrades at very high page numbers (>50K rows). Acceptable at BCCL's active record volume per status bucket. If volume grows, cursor-based is the migration path.

---

### 3. Draft-Values Bulk Upsert

Inline edits accumulate client-side in a `Map<Id, draft>`. A single **Save** dispatches **one bulkified upsert** to Apex.

```
User edits row 1  →  draftMap.set(id1, {...})
User edits row 2  →  draftMap.set(id2, {...})
User edits row 1  →  draftMap.set(id1, merged)   ← later edit wins
[Save clicked]    →  upsert [id1_draft, id2_draft]  ← single DML
```

**Why:** Per-row DML on save would scatter across the 150 DML statement governor limit for large selections. One bulkified call handles 200 records in a single limit bucket.

---

### 4. CustomEvents vs LMS

**Decision:** CustomEvents (`bubbles: true`, `composed: true`)

**Why:** All components share a DOM ancestor (`subscriptionConsole`). LMS is the correct choice only when components have **no shared DOM ancestor**. Using LMS here would add unnecessary complexity and make component coupling harder to trace.

LMS is used in the **Ad Campaign Booking Module** where `CampaignSelector` and `SlotPicker` share no DOM ancestor across page regions.

---

### 5. Imperative Apex vs @wire

**Decision:** Imperative Apex calls in the parent.

**Why:** Data loads are triggered by **user actions** (filter change, page change, save). `@wire` is reactive — it re-fires on property changes automatically, which is the right choice when you want data to refresh on reactive state changes. Here, the parent controls exactly when a reload happens, making imperative the correct pattern.

---

### 6. Security

- All SOQL uses `WITH SECURITY_ENFORCED` — CRUD/FLS enforced at query time
- `with sharing` on all Apex classes — org sharing rules respected
- Status transition rules validated in Apex — client cannot bypass via direct API call
- No hardcoded IDs anywhere — `TestDataFactory` pattern, deployable to any sandbox

---

## Apex Layer

```
SubscriptionService          @AuraEnabled entry point
    │
    ├── getSubscriptions()   Paginated fetch + count in one call
    ├── saveSubscriptions()  Bulk upsert of draft values
    └── bulkUpdateStatus()   Status update with transition validation
            │
            ▼
    SubscriptionSelector     All SOQL, WITH SECURITY_ENFORCED
            │
            ▼
    SubscriptionBatchUpdate  High-volume async status updates
                             Implements Database.Batchable + Stateful
                             Idempotent — safe to re-run
```

---

## Test Strategy

| Test type | Where | What it covers |
|-----------|-------|----------------|
| Unit | `SubscriptionServiceTest` | Service logic, validation, transition rules |
| Integration | `SubscriptionServiceTest` | Full service → selector → DML pipeline |
| Bulk boundary | `SubscriptionServiceTest` | 200+ records, governor limit edges |
| Error paths | `SubscriptionServiceTest` | Invalid status, missing Id, empty list, Cancelled transition |
| Batch | `SubscriptionServiceTest` | Full batch execute cycle |

**Target coverage: 95%+**  
No `seeAllData=true`. No hardcoded org IDs. Deployable to any sandbox without modification.

---

## Author

**Hritick Chourasia** — Salesforce Developer  
[GitHub](https://github.com/hritick84ya) · [LinkedIn](https://www.linkedin.com/in/hritick-chourasia/) · [Trailhead](https://www.salesforce.com/trailblazer/hritickchourasia)
