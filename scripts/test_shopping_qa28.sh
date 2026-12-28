#!/bin/bash
# Invoke inside shared-ios-simulator. Test id and signed-in database gate are separate.
set -euo pipefail
: "${CODEX_SIMULATOR_ID:?Use shared-ios-simulator -- bash scripts/test_shopping_qa28.sh}"
: "${FITMATCH_QA_DERIVED_DATA:?Supply QA-only DerivedData}"
result="${1:?Supply a fresh xcresult destination}"
test ! -e "$result"
tests=()
for suite in EightSecondsIntegrationTests EightSecondsStorefrontTests FitMatchDiscoveryTests FitMatchDiscoveryRetailerSmokeTests FitMatchTasteProfileTests FitMatchOfferWatchTests FitMatchAIDiagnosticTests PersonalSizeTests PersonalSizeRetailerLinkTests FitMatchFinalReleaseHeadlessAcceptanceTests FitMatchReleaseLifecycleTests FitMatchVNextContractTests; do
    tests+=("-only-testing:FitMatchTests/$suite")
done
TEST_RUNNER_FITMATCH_LIVE_DISCOVERY=1 TEST_RUNNER_FITMATCH_CHECK_E492561=1 xcodebuild \
    -project FitMatch.xcodeproj -scheme FitMatch-QA -configuration Debug-QA \
    -destination "platform=iOS Simulator,id=$CODEX_SIMULATOR_ID" -parallel-testing-enabled NO \
    -derivedDataPath "$FITMATCH_QA_DERIVED_DATA" -disableAutomaticPackageResolution \
    -resultBundlePath "$result" "${tests[@]}" test
