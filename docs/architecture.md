# Architecture — Subscription Management Console

> **Author:** Hritick Chourasia · Salesforce Developer  
> **Context:** based on patterns from a large media-subscription project  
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
│  • filterState      • pageNumber     • cursors (keyset)          │
│  • sort             • selectedRows   • draftValues               │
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
│  getSubscriptions(filter, pageSize, sort, afterValue, afterId)   │
│  saveSubscriptions(records)          ← draft values, one update  │
│  bulkUpdateStatus(recordIds, status) ← row action + bulk action  │
└──────────────────┬──────────────────────────────────────────────┘
                   │
                   ▼
┌─────────────────────────────────────────────────────────────────┐
│                  SubscriptionSelector (Apex)                     │
│                                                                  │
│  getPage(criteria, pageRequest)       USER MODE, keyset          │
│  getCount(criteria)                   USER MODE, capped at 40K   │
│  getByIds(recordIds)                  USER MODE                  │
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
| Current page + keyset cursors | Parent `pageNumber`, `cursors[]` |
| Selected rows | Parent `selectedRows` array |
| Draft edits | Parent `draftValues` array |
| Loading flag | Parent `isLoading` boolean |

Children receive slices via `@api`. Intent travels **up** via `CustomEvent`. Parent decides what to do with it.

**Why:** Prevents stale-data bugs from multiple components independently querying the same object. One source of truth. Simpler to test — parent logic tested independently of any rendering.

---

### 2. Keyset Pagination (not OFFSET)

**Options evaluated:**

| Approach | Verdict |
|----------|---------|
| Client-side filter (load all) | ❌ Heap limits at 10K+ rows; slow first paint |
| OFFSET-SOQL | ❌ Hard ceiling: OFFSET above 2,000 fails with `NUMBER_OUTSIDE_VALID_RANGE` |
| Keyset ("seek") on `(sortField, Id)` | ✅ Chosen: same cost for every page, no ceiling |

Each page asks for the rows after the last row of the previous page, with `Id` as tie-breaker so the order is total:

```
ORDER BY StartDate__c DESC NULLS LAST, Id DESC
WHERE (StartDate__c < :lastValue)
   OR (StartDate__c = :lastValue AND Id < :lastId)
   OR StartDate__c = null
LIMIT :pageSize + 1          ← the extra row means "there is a next page"
```

The parent stores the cursor (last value + Id) for each visited page, so Previous reuses it. Sorting is limited to Name, Subscriber ID, Start Date and End Date (SOQL cannot compare picklists with `<`/`>`).

**Trade-off acknowledged:** keyset moves one page at a time (first / previous / next), with no "jump to page N". On a filtered operational console that is rarely needed. The total is counted up to 40,000 (COUNT() rows count toward the 50,000 query-row limit) and shown as "40,000+" beyond that.

---

### 3. Draft-Values Bulk Update

Inline edits accumulate in the datatable's draft values. A single **Save** sends them in **one bulkified update** (only Plan Type, Start Date and End Date are editable; status goes through the transition rules).

```
User edits row 1  →  draftMap.set(id1, {...})
User edits row 2  →  draftMap.set(id2, {...})
User edits row 1  →  draftMap.set(id1, merged)   ← later edit wins
[Save clicked]    →  update [id1_draft, id2_draft]  ← single DML
```

**Why:** Per-row DML on save would scatter across the 150 DML statement governor limit for large selections. One bulkified call handles 200 records in a single limit bucket.

---

### 4. CustomEvents vs LMS

**Decision:** CustomEvents (`bubbles: true`, `composed: true`)

**Why:** All components share a DOM ancestor (`subscriptionConsole`). LMS is the correct choice only when components have **no shared DOM ancestor**. Using LMS here would add unnecessary complexity and make component coupling harder to trace.

---

### 5. Imperative Apex vs @wire

**Decision:** Imperative Apex calls in the parent.

**Why:** Data loads are triggered by **user actions** (filter change, page change, save). `@wire` is reactive — it re-fires on property changes automatically, which is the right choice when you want data to refresh on reactive state changes. Here, the parent controls exactly when a reload happens, making imperative the correct pattern.

---

### 6. Security

- All SOQL runs in **user mode** (`WITH USER_MODE`, `AccessLevel.USER_MODE`): object, field and sharing access enforced
- All DML runs as the user (`update as user`, `Database.update(..., AccessLevel.USER_MODE)`)
- Every filter value is a bind variable; dates must be `YYYY-MM-DD`; `%`/`_` in search are literal
- `with sharing` on all Apex classes
- Status transition rules validated in Apex — client cannot bypass via direct API call
- No hardcoded IDs anywhere — deployable to any sandbox

---

## Apex Layer

```
SubscriptionService          @AuraEnabled entry point
    │
    ├── getSubscriptions()   Keyset page + capped count in one call
    ├── saveSubscriptions()  One update for all draft values (whitelisted fields)
    ├── bulkUpdateStatus()   ≤200 records, all-or-nothing, transition rules
    └── isValidTransition()  Shared by console and batch
            │
            ▼
    SubscriptionSelector     All SOQL, user mode, bind variables
            │
            ▼
    SubscriptionBatchUpdate  High-volume async status updates
                             Same transition rules; invalid rows skipped and counted
                             Partial success per chunk; idempotent — safe to re-run
```

---

## Test Strategy

| Test type | Where | What it covers |
|-----------|-------|----------------|
| Keyset walk | `SubscriptionServiceTest` | Every record exactly once: by Name, ties on Start Date, nulls on End Date (both directions), with filters, and **2,210 rows past the OFFSET ceiling** |
| Filters | `SubscriptionServiceTest` | Status, plan, date range, search with literal `%`, injection attempt in a date, unknown sort field, count cap |
| Save | `SubscriptionServiceTest` | Plan update, 200 rows in one DML, missing Id, status edit refused, bad picklist value, end before start |
| Status | `SubscriptionServiceTest` | Valid change, all-or-nothing when one record is Cancelled, empty / >200 / bad status |
| Security | `SubscriptionServiceTest` | User without access is refused; user with `Subscription_Console_Access` can read and update; all tests run as that user |
| Batch | `SubscriptionServiceTest` | Full batch run; invalid transitions skipped and counted |
| LWC | Jest (`__tests__`) | Cursor passed on next/previous, no paging past the end, sort resets, debounced filters, bulk-button rules, drafts kept on failed save, error display |

**Results:** 26 Apex tests, 92% coverage; 16 Jest tests.
No `seeAllData=true`. No hardcoded org IDs.

-----------|-------|----------------|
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
