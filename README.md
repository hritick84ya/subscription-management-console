# Subscription Management Console

[![CI](https://github.com/hritick84ya/subscription-management-console/actions/workflows/ci.yml/badge.svg)](https://github.com/hritick84ya/subscription-management-console/actions/workflows/ci.yml)
![Apex tests](https://img.shields.io/badge/Apex_tests-26_passing-2e844a)
![Apex coverage](https://img.shields.io/badge/Apex_coverage-92%25-2e844a)
![Jest tests](https://img.shields.io/badge/Jest_tests-16_passing-2e844a)
![API](https://img.shields.io/badge/API-v66.0-0176d3)

A Salesforce Lightning Web Component console for working through tens of thousands of subscription records:
filter, sort, page, edit inline and change status in bulk, without ever loading the whole table into the browser.
It is based on patterns I used on a large media-subscription project.

**What it shows**

- **Keyset pagination** that keeps going past row 2,000, where SOQL `OFFSET` stops. Every page costs one query, whether it is page 1 or page 400.
- **A parent that owns all state**, with two presentational children that only emit events.
- **Service and Selector Apex layers.** Every query and every DML statement runs in **user mode**, and every filter value is a bind variable.
- **Status transition rules** (Cancelled is terminal) enforced on the server. The console, inline edit and the batch job all share them.
- **Tests:** 26 Apex tests (92% coverage), including a walk past row 2,000 and a user with no access. 16 Jest tests cover the components.

---

## Architecture

```mermaid
flowchart TD
    subgraph LWC
        C[subscriptionConsole<br/><i>owns filters, sort, cursors,<br/>selection, drafts</i>]
        F[subscriptionFilters<br/><i>emits filterchange</i>]
        T[subscriptionDataTable<br/><i>emits pagechange, sort, save,<br/>rowaction, selectionchange</i>]
        F -- filterchange --> C
        T -- events --> C
        C -- "@api records, cursors state" --> T
    end
    C -- imperative Apex --> S[SubscriptionService<br/><i>validation, transition rules,<br/>DML as user</i>]
    S --> Q[SubscriptionSelector<br/><i>all SOQL, user mode,<br/>bind variables, keyset</i>]
    B[SubscriptionBatchUpdate<br/><i>large status changes</i>] --> S
    Q --> O[(Subscription__c)]
```

Only `subscriptionConsole` calls Apex. The children never import an Apex method: data arrives through `@api` and intent leaves as a `CustomEvent`.
More detail is in [docs/architecture.md](docs/architecture.md).

---

## Key design decisions

### 1. Keyset pagination instead of OFFSET

SOQL `OFFSET` has a hard ceiling. Asking for anything beyond row 2,000 fails with `NUMBER_OUTSIDE_VALID_RANGE`, so a console built on `OFFSET` can't reach most of a 10K-row table.
This console asks for **the rows that sort after the last row of the previous page**:

```sql
SELECT ... FROM Subscription__c
WHERE <filters>
  AND (StartDate__c < :lastValue
       OR (StartDate__c = :lastValue AND Id < :lastId)
       OR StartDate__c = null)              -- nulls sort last
ORDER BY StartDate__c DESC NULLS LAST, Id DESC
LIMIT :pageSize + 1                          -- the extra row says "there is a next page"
```

- **`Id` as tie-breaker.** It makes the order total, so no row is skipped or repeated even when hundreds of rows share a date.
- **Remembered cursors.** The parent keeps the last row of each visited page, so Previous reuses a stored cursor.
- **Sortable fields.** You can sort by Name, Subscriber ID, Start Date and End Date. Picklists are excluded because SOQL can't use `<` or `>` on them.
- **Capped count.** `COUNT()` rows count toward the 50,000 query-row limit, so the count stops at 40,000 and the console shows "40,000+".
- **Trade-off.** Keyset pages move one step at a time (first, previous, next). There is no "jump to page 37", which you rarely need on an operational console with filters.

The tests prove it. `keyset_pagesPastRow2000_whereOffsetWouldFail` walks 2,210 records and checks each comes back exactly once. Other tests walk sorts with heavy ties and with empty values in both directions.

### 2. The parent owns all state

| State | Owner |
|---|---|
| Filters, sort, page number, keyset cursors | `subscriptionConsole` |
| Selected rows, draft edits, loading, errors | `subscriptionConsole` |
| Rendering, pager buttons, empty state | `subscriptionDataTable` (from `@api`) |
| Filter inputs | `subscriptionFilters` (emits the full filter state on every change) |

Having a single owner prevents stale data from two components querying the same object. Filter changes are debounced (300 ms), and responses that arrive after a newer request are ignored, so fast typing can't show old results.

### 3. Security in user mode

- **Reads:** `Database.queryWithBinds(..., AccessLevel.USER_MODE)` and `WITH USER_MODE` enforce object, field and sharing access for the signed-in user.
- **Writes:** `update as user` and `Database.update(..., AccessLevel.USER_MODE)`. A user without edit access gets an error instead of a silent system-mode write.
- **Filter input:** status, plan, search text and dates are bind variables. Dates must be `YYYY-MM-DD`, and `%` and `_` typed into search are matched literally.
- **Inline edit** can change only Plan Type, Start Date and End Date. Status changes must go through the transition rules.

### 4. Status rules on the server

| From \ To | Active | Suspended | Cancelled |
|---|---|---|---|
| **Pending** | ✅ | ✅ | ❌ (activate or suspend first) |
| **Active** | — | ✅ | ✅ |
| **Suspended** | ✅ | — | ✅ |
| **Cancelled** | ❌ terminal | ❌ terminal | — |

- **Bulk buttons** are enabled only when *every* selected row allows the action.
- **Row actions** offer only the valid moves for that row.
- **The server** re-checks every change. A bulk update is all-or-nothing, and its error names the records that blocked it.

### 5. One DML statement per save

Inline edits collect in the datatable's draft values, and Save sends them in **one** `update` (a test asserts `Limits.getDmlStatements() == 1` for 200 rows). If the save fails, the drafts are kept so the user can fix them.

### 6. Batch for big changes

The console updates up to 200 records at once. For larger sets, `SubscriptionBatchUpdate` applies the same transition rules. Records that can't move are skipped and counted, and one bad record does not roll back the other 199 in its chunk:

```apex
SubscriptionBatchUpdate.launch(recordIds, 'Suspended', 'Campaign suspension run');
```

---

## What gets deployed

| Type | Name | Purpose |
|---|---|---|
| Custom object | `Subscription__c` | Subscriber Id, Status, Plan Type, Start/End Date, history on Status |
| Lightning app | **Subscriptions** | Console tab + Subscriptions list |
| App page + tab | `Subscription_Console` | Hosts `subscriptionConsole` |
| LWC | `subscriptionConsole`, `subscriptionDataTable`, `subscriptionFilters` | The console |
| Apex | `SubscriptionService`, `SubscriptionSelector`, `SubscriptionBatchUpdate` | Logic, queries, batch |
| Apex test | `SubscriptionServiceTest` | 26 tests |
| Permission set | `Subscription_Console_Access` | App, tabs, Apex class, read/create/edit (no delete) |

---

## Setup

Prerequisites: [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli) and a Developer Edition org or sandbox.

```bash
git clone https://github.com/hritick84ya/subscription-management-console.git
cd subscription-management-console

sf org login web --alias my-org
./scripts/setup.sh my-org
```

`setup.sh` does four things:
- deploys everything and runs the Apex tests
- assigns the permission set to you
- loads 1,000 sample subscriptions from `data/Subscription__c.csv`
- opens the **Subscriptions** app

Give other users the **Subscription Console Access** permission set.

> A Developer Edition org has 5 MB of data storage (about 2,500 custom records), so the sample is 1,000 rows. Paging past row 2,000 is proven by the Apex test, which runs on test data that doesn't count toward storage.

### Running the tests

```bash
# Apex
sf apex run test --class-names SubscriptionServiceTest --code-coverage --result-format human --target-org my-org

# Jest (LWC)
npm install
npm test
```

---

## Project structure

```
force-app/main/default/
├── applications/Subscriptions.app-meta.xml
├── classes/
│   ├── SubscriptionService.cls        # @AuraEnabled entry points, rules, DML as user
│   ├── SubscriptionSelector.cls       # all SOQL: user mode, binds, keyset
│   ├── SubscriptionBatchUpdate.cls    # large status changes
│   └── SubscriptionServiceTest.cls
├── flexipages/Subscription_Console.flexipage-meta.xml
├── lwc/
│   ├── subscriptionConsole/           # parent: state + Apex
│   ├── subscriptionDataTable/         # datatable + pager
│   └── subscriptionFilters/           # filter bar
├── objects/Subscription__c/
├── permissionsets/Subscription_Console_Access.permissionset-meta.xml
└── tabs/
```

---

## Author

**Hritick Chourasia** — Salesforce Developer
[GitHub](https://github.com/hritick84ya) · [LinkedIn](https://www.linkedin.com/in/hritick-chourasia/) · [Trailhead](https://www.salesforce.com/trailblazer/hritickchourasia)

Licensed under the [MIT License](LICENSE).
