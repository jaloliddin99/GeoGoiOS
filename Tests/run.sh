#!/bin/bash
# Tests of the ride and call logic that needs neither a phone nor a server. Run on a Mac: bash Tests/run.sh
cd "$(dirname "$0")/.." || exit 1
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

FILES=()
while IFS= read -r file; do FILES+=("Geo Go/Ride/$file"); done < Tests/ride/files.txt
C="Geo Go/Ride/Calls"

ride() { swiftc -swift-version 5 -o "$OUT/ride" "${FILES[@]}" Tests/ride/*.swift && "$OUT/ride"; }

# calls <name> <files of Geo Go/Ride/Calls>...
calls() {
  local name=$1 sources=(); shift
  for file in "$@"; do sources+=("$C/$file"); done
  swiftc -swift-version 5 -suppress-warnings -parse-as-library -D DEBUG -o "$OUT/$name" "${sources[@]}" "Tests/calls/$name.swift" \
    && "$OUT/$name" > "$OUT/$name.said" 2>&1
  local result=$?
  # What the calls log on the way is of no interest here.
  [ -f "$OUT/$name.said" ] && grep -v "^VoIP: " "$OUT/$name.said"
  return $result
}

SERVER=(Sip/SipClient.swift Server/{VoipAsync,VoipConfig,VoipContract,VoipHttp}.swift)
ride & JOBS=($!)
calls SipTests Sip/{SipClient,SipMessage,SipDigest,SipClock,SipChannel,CallMedia,SipUserAgent}.swift & JOBS+=($!)
calls FlowTests "${SERVER[@]}" Server/{VoipCalling,CallIntentStarter,VoipSession,VoipCalls}.swift & JOBS+=($!)
calls SignInTests "${SERVER[@]}" TestServer/{PilotLogin,PilotSignIn,PilotTickets}.swift & JOBS+=($!)
calls ControllerTests Sip/SipClient.swift Server/VoipCalling.swift Screen/{CallController,CallCue}.swift & JOBS+=($!)

FAILED=0
for job in "${JOBS[@]}"; do wait "$job" || FAILED=1; done
[ $FAILED = 0 ] && echo "All tests passed." || echo "SOME TESTS FAILED."
exit $FAILED
