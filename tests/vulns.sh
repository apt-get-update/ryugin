#!/bin/sh
# vulns.sh: govulncheck on the desktop and the Sailfish OS builds: the known vulnerabilities
# that the code really reaches, in the modules and in Go's standard library (the Go that
# builds: go.mod's toolchain). The README's vulns badge: none, or the ones found (red);
# a missing govulncheck fails too. Install: go install golang.org/x/vuln/cmd/govulncheck@latest
set -u
cd "$(dirname "$0")/.." || exit 1
badge() { tests/badge.sh vulns "$1" ${2:+"$2"} > docs/vulns.svg; }
if ! command -v govulncheck >/dev/null 2>&1; then
	echo "vulns: not run, govulncheck not installed"
	badge "not run" fail
	exit 1
fi
log=$(mktemp)
trap 'rm -f "$log"' EXIT
# Exit 3: vulnerabilities found; anything else but 0: it could not run.
rc=0
govulncheck ./app/... > "$log" 2>&1 || rc=$?
[ $rc -eq 0 ] || [ $rc -eq 3 ] || { cat "$log"; echo "vulns: govulncheck failed"; badge failed fail; exit 1; }
rc2=0
govulncheck -tags silica ./app >> "$log" 2>&1 || rc2=$?
[ $rc2 -eq 0 ] || [ $rc2 -eq 3 ] || { cat "$log"; echo "vulns: govulncheck failed (silica)"; badge failed fail; exit 1; }
ids=$(sed -n 's/^Vulnerability #[0-9]*: \(GO-[0-9-]*\).*/\1/p' "$log" | sort -u)
if [ -z "$ids" ]; then
	echo "vulns: none reached"
	badge none
	exit 0
fi
cat "$log"
n=$(printf '%s\n' "$ids" | wc -l)
echo "vulns: $n found: $(printf '%s\n' "$ids" | tr '\n' ' ')"
badge "$n found" fail
exit 1
