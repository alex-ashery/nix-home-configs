# Crit hands "Finish Review" to a waiting agent as an in-memory SSE event.
# If the client is killed (e.g. by a Claude Code restart), the detached daemon
# survives but the event is discarded. Reconnecting then starts another round
# and blocks instead of delivering the finish the reviewer already submitted.
#
# This hook runs daemon-side on every finish whether or not a client is
# attached, so each round leaves a record an agent can pick up later.

umask 077
handoff_dir="${CRIT_HANDOFF_DIR:-$HOME/.crit/handoff}"
mkdir -p "$handoff_dir"

session="${CRIT_SESSION_KEY:-unknown}"
record="$handoff_dir/$session.json"

# CRIT_REVIEW_PATH is the review directory; review_round lives in the file.
round=0
if [ -f "${CRIT_REVIEW_PATH:-}/review.json" ]; then
  round="$(jq -r '.review_round // 0' "$CRIT_REVIEW_PATH/review.json" 2>/dev/null || echo 0)"
fi
case "$round" in '' | *[!0-9]*) round=0 ;; esac

payload="$(cat)"
[ -n "$payload" ] || payload='{}'

# CRIT_UNRESOLVED_COUNT and friends come from the daemon's in-memory session
# and can lag comments written straight to the review file. The payload's
# comment arrays are rebuilt per finish, so take the count from those instead.
tmp="$(mktemp "$handoff_dir/.$session.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
printf '%s' "$payload" | jq \
  --arg session "$session" \
  --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg resume_cmd "${CRIT_NEXT_ROUND_CMD:-crit --session $session}" \
  --arg comments_cmd "${CRIT_COMMENTS_CMD:-}" \
  --arg repo "$PWD" \
  --arg mode "${CRIT_MODE:-}" \
  --argjson round "$round" \
  '{
    session_key:      $session,
    finished_at:      $finished_at,
    review_round:     $round,
    repo:             $repo,
    mode:             $mode,
    resume_cmd:       $resume_cmd,
    comments_cmd:     $comments_cmd,
    approved:         (.approved == true),
    unresolved_count: ((.comments_unresolved_json // []) | length),
    comments:         (.comments_unresolved_json // []),
    claimed:          false
  }' > "$tmp"
mv -f "$tmp" "$record"

jq -c '{session_key, finished_at, review_round, approved, unresolved_count, repo}' \
  "$record" >> "$handoff_dir/log.jsonl" 2>/dev/null || true

# Records expire after two weeks; log.jsonl keeps the finish history.
find "$handoff_dir" -maxdepth 1 -name '*.json' -mtime +14 -delete 2>/dev/null || true

# Nothing wakes a detached agent on its own. Set CRIT_HANDOFF_NOTIFY=0 to
# silence the macOS notification; other platforms still persist the handoff.
if [ "${CRIT_HANDOFF_NOTIFY:-1}" = "1" ] && command -v osascript >/dev/null 2>&1; then
  unresolved="$(jq -r '.unresolved_count' "$record")"
  where="${PWD##*/}"
  if [ "$unresolved" -gt 0 ]; then
    body="$unresolved comment(s) to address in $where - run: ${CRIT_NEXT_ROUND_CMD:-crit --session $session}"
  else
    body="Review approved in $where - no changes requested."
  fi
  osascript - "$body" "Crit round $round finished" >/dev/null 2>&1 <<'APPLESCRIPT' || true
on run argv
  display notification (item 1 of argv) with title (item 2 of argv)
end run
APPLESCRIPT
fi
