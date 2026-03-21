#!/bin/bash
# setup.sh — First-time deployment script
# Usage: bash scripts/setup.sh <org-alias>

set -e

ORG_ALIAS=${1:-"my-org"}

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Subscription Management Console — Setup"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# Step 1: Auth check
echo "▶ Checking org auth for alias: $ORG_ALIAS"
sf org display --target-org "$ORG_ALIAS" > /dev/null 2>&1 || {
    echo "  Org not found. Logging in..."
    sf org login web --alias "$ORG_ALIAS"
}
echo "  ✓ Org authenticated"

# Step 2: Deploy custom object + fields first
echo ""
echo "▶ Deploying custom object (Subscription__c)..."
sf project deploy start \
    --source-dir force-app/main/default/objects \
    --target-org "$ORG_ALIAS" \
    --wait 10
echo "  ✓ Object deployed"

# Step 3: Deploy Apex classes
echo ""
echo "▶ Deploying Apex classes..."
sf project deploy start \
    --source-dir force-app/main/default/classes \
    --target-org "$ORG_ALIAS" \
    --wait 10
echo "  ✓ Apex deployed"

# Step 4: Deploy LWC
echo ""
echo "▶ Deploying LWC components..."
sf project deploy start \
    --source-dir force-app/main/default/lwc \
    --target-org "$ORG_ALIAS" \
    --wait 10
echo "  ✓ LWC deployed"

# Step 5: Run tests
echo ""
echo "▶ Running Apex tests..."
sf apex run test \
    --class-names SubscriptionServiceTest \
    --target-org "$ORG_ALIAS" \
    --result-format human \
    --wait 10
echo "  ✓ Tests complete"

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  ✓ Setup complete!"
echo ""
echo "  Next: Add 'subscriptionConsole' to a"
echo "  Lightning App Page in Setup → App Builder"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
