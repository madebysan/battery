#!/bin/bash
# Puts a CSV of blood pressure averages straight into Battery on a paired iPhone. Battery imports it the next time
# it is opened; an unlocked phone opens it right away. Needs a Debug build signed on this Mac. Prints counts, never a reading.
#
#   scripts/send-pressure.sh <file.csv> <device udid>     send, then wait up to 30 seconds for the counts
#   scripts/send-pressure.sh --result <device udid>       what the last import did
set -euo pipefail
file=${1:?"a CSV file, or --result"}; device=${2:?"a device udid"}
app=com.santiagoalonso.battery
work=$(mktemp -d); trap 'rm -f "$work"/*; rmdir "$work"' EXIT
box=(--device "$device" --domain-type appDataContainer --domain-identifier "$app")

# Shows the counts of the import named $1, or of the last one when $1 is empty. Fails when there is none yet.
result() {
    rm -f "$work/result.json"
    xcrun devicectl device copy from "${box[@]}" --source Library/Caches/pressure-import-result.json \
        --destination "$work/result.json" >/dev/null 2>&1 || return 1
    grep -q "$1" "$work/result.json" || return 1
    python3 - "$work/result.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
if r.get("error"): print("Not imported: " + r["error"])
else: print("{new} new, {changed} updated, {same} already there, {withoutZone} without a time zone, {unusable} unusable; {stored} imported in total".format(**r))
PY
}

if [ "$file" = --result ]; then
    result "" || { echo "No import has run yet." >&2; exit 1; }
    exit
fi

run=$(uuidgen)
cp "$file" "$work/pressure-import-$run.csv"
xcrun devicectl device copy to "${box[@]}" --source "$work/pressure-import-$run.csv" \
    --destination "Library/Caches/pressure-import-$run.csv" >/dev/null
if ! xcrun devicectl device process launch --device "$device" --terminate-existing "$app" -- -Route pressureImport >/dev/null 2>&1; then
    echo "Waiting in Battery: the phone is locked. It imports the next time Battery is opened."
    exit
fi
for _ in $(seq 1 10); do
    sleep 2
    result "$run" && exit
done
echo "Sent, but Battery has not answered yet. Check later with --result." >&2
exit 1
