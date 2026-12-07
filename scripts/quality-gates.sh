#!/usr/bin/env bash
# Hemmelig quality gates. Run automatically by .husky/pre-push,
# or manually: scripts/quality-gates.sh
# Skip with: git push --no-verify
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

step() { printf '\n==> %s\n' "$1"; }

# E2E and hurl tests need port 5173 for a fresh instance.
if curl -sf -o /dev/null --max-time 2 http://localhost:5173/; then
    echo "Port 5173 is in use. Stop the dev server first — the test gates need a fresh instance." >&2
    exit 1
fi

step "1/7 Prettier format check"
npm run format:check

step "2/7 Build (icons + frontend)"
npm run build

step "3/7 Go build + test"
(
    cd cli-go
    go build ./...
    go test ./...
)

step "4/7 actionlint workflows"
jactionlint .github/workflows/*.yml .github/workflows/*.yaml

step "5/7 helm lint"
helm lint helm/hemmelig

step "6/7 E2E tests"
npm run test:e2e

step "7/7 Hurl API tests (fresh throwaway instance)"
DB="database/hurl-gate.db"
VITE_LOG="$(mktemp)"
rm -f "$DB"
DATABASE_URL="file:./$DB" npx prisma migrate deploy > /dev/null

DATABASE_URL="file:./$DB" ./node_modules/.bin/vite --host > "$VITE_LOG" 2>&1 &
VITE_PID=$!
trap 'kill "$VITE_PID" 2>/dev/null || true; rm -f "$DB" "$VITE_LOG"' EXIT

READY=0
for _ in $(seq 1 30); do
    if curl -sf -o /dev/null http://127.0.0.1:5173/api/setup/status; then
        READY=1
        break
    fi
    sleep 2
done
if [ "$READY" -ne 1 ]; then
    echo "Test instance did not come up on port 5173:" >&2
    tail -20 "$VITE_LOG" >&2
    exit 1
fi

if ! npm run test; then
    echo "Hurl test failed. Test instance log:" >&2
    tail -20 "$VITE_LOG" >&2
    exit 1
fi

printf '\nAll quality gates passed.\n'