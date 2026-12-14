#!/usr/bin/env bash
# First-time setup: deploy, run Apex tests, assign the permission set,
# load sample data and open the Subscriptions app.
# Usage: ./scripts/setup.sh <org-alias>
set -euo pipefail

ORG="${1:?Usage: ./scripts/setup.sh <org-alias>}"
cd "$(dirname "$0")/.."

echo "▶ Deploying to $ORG and running SubscriptionServiceTest"
sf project deploy start --target-org "$ORG" --source-dir force-app \
    --test-level RunSpecifiedTests --tests SubscriptionServiceTest --wait 30

echo "▶ Assigning Subscription_Console_Access"
sf org assign permset --name Subscription_Console_Access --target-org "$ORG" \
    || echo "  (already assigned)"

existing=$(sf data query --target-org "$ORG" --query "SELECT COUNT() FROM Subscription__c" --json \
    | sed -n 's/.*"totalSize": *\([0-9]*\).*/\1/p' | head -1)
if [ "${existing:-0}" -eq 0 ]; then
    echo "▶ Loading 1,000 sample subscriptions"
    sf data import bulk --sobject Subscription__c --file data/Subscription__c.csv \
        --line-ending LF --target-org "$ORG" --wait 10
else
    echo "▶ $existing subscriptions already present; skipping sample data"
fi

echo "▶ Opening the Subscriptions app"
sf org open --target-org "$ORG" --path lightning/n/Subscription_Console
