#!/bin/zsh
# Builds and runs the iOS host tests that need no database or simulator.
# BackendIntegrationTests needs a real API and runs via `npm run test:ios` in backend/.
set -euo pipefail
cd "${0:A:h}/../../.."
app=ios/MasterApp/MasterApp
tests=ios/MasterApp/Tests
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sources=(${(f)"$(grep -vE '^\s*(#|$)' $tests/host-test-sources.txt | sed "s|^|$app/|")"})

run() { # <test name> <TZ> [extra sources...]
  local name=$1 zone=$2; shift 2
  swiftc -suppress-warnings -D DEBUG -module-cache-path "$work/modules" $sources $tests/Support/SuccessBanner.swift "$@" "$tests/$name.swift" -o "$work/$name"
  TZ=$zone "$work/$name" > "$work/$name.log" 2>&1 || { cat "$work/$name.log"; echo "FAIL $name"; exit 1; }
  echo "PASS $name"
}

run BackendTransportTests America/Los_Angeles
run ContactPhoneFormatTests Asia/Almaty
for name in AppUpdateTests AuthSessionTests PushCenterTests CodeVerificationTests AccountDeletionViewModelTests SupportViewModelTests RegistrationFlowTests ProfileStoreTests ClientsViewModelTests PromotionsStoreTests BookingSettingsStoreTests NotificationsStoreTests HistoryStoreTests ExpensesViewModelTests ReportsViewModelTests SubscriptionTests BookingsStoreTests AppointmentHistoryTests AppointmentCancellationTests BookingCalendarTests ScheduleCalendarLayoutTests HTTPDebugLogTests FreeSlotsTests ScheduleStoreTests NewAppointmentFlowTests TimelineCreateTests; do
  [[ -f $tests/$name.swift ]] && run $name Asia/Almaty $app/Features/Schedule/ScheduleCalendarLayout.swift
done
