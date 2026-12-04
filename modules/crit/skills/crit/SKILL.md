---
name: crit
description: Launch Crit's interactive review loop for code, plans, or pages when the user explicitly asks to use Crit.
---

Read and follow the official instructions for your agent:

- Claude Code: [claude-code.md](claude-code.md)
- Codex: [codex.md](codex.md)

## Check for a finished round before blocking

Crit delivers "Finish Review" to a waiting `crit` client as a live event only
and never replays it. If this session's `crit` task was killed (a Claude Code
restart does that, while the detached daemon keeps serving the browser), the
click was discarded. The next blocking `crit` call starts another round and
waits for a further click instead of returning the review already submitted.

The `on_finish_*` hooks record every finish regardless of whether a client was
attached. These recovery instructions take precedence over the upstream
instructions to always make a blocking call. Before launching or resuming a
blocking `crit` call, check for unclaimed records in the repository root:

```bash
handoff_dir="${CRIT_HANDOFF_DIR:-$HOME/.crit/handoff}"
if [ -d "$handoff_dir" ]; then
  find "$handoff_dir" -maxdepth 1 -name '*.json' -exec \
    jq -s --arg repo "$PWD" 'map(select(.repo == $repo and .claimed == false))' {} +
fi
```

Match `session_key` to the review you are resuming; several reviews can share
a repository. A matching record means that round finished and has not yet
been marked handled. Process it without a blocking `crit` call first:

- `unresolved_count > 0`: address its `comments` and reply to each as usual.
  A blocking call first would wait for a click the reviewer has already made.
- `approved: true`: the review is finished. Mark it claimed and stop the loop;
  do not reopen it.

After handling the finish, mark the record claimed so a later session does
not replay it. Do this for finishes received through the normal live client
too. Use the `session_key` and `finished_at` from the record you processed:

```bash
f="${CRIT_HANDOFF_DIR:-$HOME/.crit/handoff}/<session>.json"
finished_at='<finished_at from the processed record>'
tmp="$(mktemp "${f}.XXXXXX")"
jq --arg finished_at "$finished_at" \
  'if .finished_at == $finished_at then .claimed = true else . end' \
  "$f" > "$tmp" && mv "$tmp" "$f"
```

For unresolved feedback, check again for any newer unclaimed finish before
starting the next round with `resume_cmd`. If no relevant unclaimed record
exists, follow the upstream blocking review flow as usual.

`~/.crit/handoff/log.jsonl` keeps the finish history for debugging (under
`CRIT_HANDOFF_DIR` when overridden). Records expire after two weeks. Note that
`review_round` only advances once a client picks the round up, so use
`finished_at` to tell successive finishes apart.
