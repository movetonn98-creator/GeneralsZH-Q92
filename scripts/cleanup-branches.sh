#!/data/data/com.termux/files/usr/bin/bash
# Safely clean obsolete branches in movetonn98-creator/GeneralsZH-Q92.
# Default: dry-run. Execute only with --execute.
set -Eeuo pipefail

OWNER="movetonn98-creator"
REPO="GeneralsZH-Q92"
API="https://api.github.com/repos/${OWNER}/${REPO}"

KEEP=(
  "main"
  "q92-turnip-v26.0.0-r8-test"
  "q92-r8-dxvk-compiler-tune"
  "q92-r8-aniso8-test"
  "q92-r8-vulkan-shader-diagnostic-20261205"
)

EXECUTE=false
if [[ "${1:-}" == "--execute" ]]; then
  EXECUTE=true
elif [[ -n "${1:-}" ]]; then
  echo "Usage: bash scripts/cleanup-branches.sh [--execute]"
  exit 2
fi

for cmd in curl jq; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "Missing dependency: $cmd"
    echo "Install in Termux: pkg install curl jq"
    exit 1
  }
done

if [[ -z "${GITHUB_TOKEN:-}" ]]; then
  read -rsp "GitHub token (not stored): " GITHUB_TOKEN
  echo
fi
[[ -n "$GITHUB_TOKEN" ]] || { echo "No token supplied."; exit 1; }

api_get() {
  curl --fail --silent --show-error \
    -H "Authorization: Bearer $GITHUB_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" "$1"
}

echo "Repository: ${OWNER}/${REPO}"
if "$EXECUTE"; then
  echo "MODE: DELETE (after confirmation)"
  read -rp "Type DELETE ${REPO} to continue: " confirmation
  [[ "$confirmation" == "DELETE ${REPO}" ]] || { echo "Cancelled."; exit 0; }
else
  echo "MODE: DRY RUN (nothing will be deleted)"
fi
echo

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

page=1
while :; do
  data="$(api_get "${API}/branches?per_page=100&page=${page}")"
  count="$(jq 'length' <<< "$data")"
  [[ "$count" -gt 0 ]] || break
  jq -r '.[].name' <<< "$data" >> "$tmp"
  ((page += 1))
done

deleted=0
kept=0
review=0
failed=0

while IFS= read -r branch; do
  [[ -n "$branch" ]] || continue
  protected=false
  for name in "${KEEP[@]}"; do
    if [[ "$branch" == "$name" ]]; then protected=true; break; fi
  done

  if "$protected"; then
    echo "[KEEP]   $branch"
    ((kept += 1))
    continue
  fi

  # Other R8-named branches are deliberately not deleted automatically.
  # They may contain unique diagnostic work and must be compared first.
  if [[ "$branch" == q92-r8-* ]]; then
    echo "[REVIEW] $branch  (R8 branch; compare before deleting)"
    ((review += 1))
    continue
  fi

  if ! "$EXECUTE"; then
    echo "[WOULD DELETE] $branch"
    continue
  fi

  encoded="$(jq -rn --arg value "$branch" '$value|@uri')"
  code="$(curl --silent --show-error -o /tmp/gh-branch-delete-response \
    -w '%{http_code}' -X DELETE \
    -H "Authorization: Bearer $GITHUB_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "${API}/git/refs/heads/${encoded}")"

  if [[ "$code" == "204" ]]; then
    echo "[DELETED] $branch"
    ((deleted += 1))
  else
    echo "[FAILED] $branch (HTTP $code)"
    cat /tmp/gh-branch-delete-response 2>/dev/null || true
    echo
    ((failed += 1))
  fi
done < "$tmp"

echo
echo "Summary: kept=$kept review_required=$review deleted=$deleted failed=$failed"
if ! "$EXECUTE"; then
  echo "Dry run only. No branch was changed."
  echo "After reviewing the list, run with --execute to delete non-R8 branches."
fi
