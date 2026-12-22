#!/usr/bin/env bash

# Force host-level Claude Code settings that must not live in this repo.
# ~/.claude/settings.json is deliberately untracked (it holds the plugin list
# and marketplace config), so we merge individual keys into whatever is
# already there rather than symlinking or overwriting the file.
#
# bin/nn sets the same env vars for nono-sandboxed sessions. Setting them here
# covers plain `claude` runs, which never go through bin/nn.

set -eu -o pipefail

SETTINGS="$HOME/.claude/settings.json"

mkdir -p "$(dirname "$SETTINGS")"

if [[ ! -f $SETTINGS ]]; then
    echo '{}' >"$SETTINGS"
fi

set_env_key() {
    local key=$1 value=$2

    if jq -e --arg k "$key" --arg v "$value" '.env[$k] == $v' "$SETTINGS" >/dev/null; then
        return
    fi

    jq --arg k "$key" --arg v "$value" '.env[$k] = $v' "$SETTINGS" >"$SETTINGS.tmp"
    mv "$SETTINGS.tmp" "$SETTINGS"
    echo "set env.$key=$value in $SETTINGS"
}

# Removes an env var a previous run set, since the merge never drops keys.
unset_env_key() {
    local key=$1

    if ! jq -e --arg k "$key" '.env | has($k)' "$SETTINGS" >/dev/null; then
        return
    fi

    jq --arg k "$key" 'del(.env[$k])' "$SETTINGS" >"$SETTINGS.tmp"
    mv "$SETTINGS.tmp" "$SETTINGS"
    echo "removed env.$key from $SETTINGS"
}

# Like set_env_key, but for a top-level key whose value is raw JSON (bool,
# number, string, object) rather than a string env var.
set_key() {
    local key=$1 value=$2

    if jq -e --arg k "$key" --argjson v "$value" '.[$k] == $v' "$SETTINGS" >/dev/null; then
        return
    fi

    jq --arg k "$key" --argjson v "$value" '.[$k] = $v' "$SETTINGS" >"$SETTINGS.tmp"
    mv "$SETTINGS.tmp" "$SETTINGS"
    echo "set $key=$value in $SETTINGS"
}

# Like set_key, but for a key nested one level under a top-level object (e.g.
# .attribution.sessionUrl). Merges into the parent object so sibling keys the
# user set themselves survive rather than being clobbered.
set_nested_key() {
    local parent=$1 key=$2 value=$3

    if jq -e --arg p "$parent" --arg k "$key" --argjson v "$value" \
        '.[$p][$k] == $v' "$SETTINGS" >/dev/null; then
        return
    fi

    jq --arg p "$parent" --arg k "$key" --argjson v "$value" \
        '.[$p][$k] = $v' "$SETTINGS" >"$SETTINGS.tmp"
    mv "$SETTINGS.tmp" "$SETTINGS"
    echo "set $parent.$key=$value in $SETTINGS"
}

# Pin the claude binary; installer/claude.sh owns which version we land on.
set_env_key DISABLE_AUTOUPDATER 1

# ...but keep plugins updating, which DISABLE_AUTOUPDATER would otherwise
# freeze alongside the CLI.
set_env_key FORCE_AUTOUPDATE_PLUGINS 1

# Opt out of Statsig telemetry and Datadog error reporting.
set_env_key DISABLE_TELEMETRY 1
set_env_key DISABLE_ERROR_REPORTING 1

# Don't load the claude.ai account's connectors (Gmail, Drive, Docs, ...) into
# every repo; add any MCP server a project needs at project or local scope.
set_env_key ENABLE_CLAUDEAI_MCP_SERVERS false

# Compact automatically instead of needing a manual /compact. Compaction fires
# at window-33k (20k reserved for output, 13k buffer), and the window itself is
# clamped to the model max -- so on a 200k model anything above 200000 is a
# no-op, and anything below just compacts sooner for no saving. 200000 is the
# max useful value; it also keeps the clamp meaningful if 1M context is ever
# re-enabled above.
set_key autoCompactEnabled true
set_key autoCompactWindow 200000

# Stay on 200k-class context instead of the native 1M window some models (e.g.
# Sonnet 5) offer. Long context is rarely worth the spend here, and a hard
# ceiling keeps sessions focused. This is the setting that actually caps token
# spend -- autoCompactWindow above only moves when compaction fires.
set_env_key CLAUDE_CODE_DISABLE_1M_CONTEXT 1

# Cap concurrently-running subagents so one message can't fan out unbounded
# background agents. Added in claude 2.1.217; defaults to 64 since 2.1.349 (was
# 20). Inert on older versions. DISABLE_AUTOUPDATER above means installer/claude.sh decides
# when we actually land on a version that reads this.
set_env_key CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS 5

# Allowlist the models offered by /model, --model, ANTHROPIC_MODEL and resume.
# Experimental: unverified whether this key is honored; harmless if ignored
# since it only narrows an allowlist. The pinned opus ids below are listed
# explicitly so they match the allowlist exactly rather than relying on the
# "opus" family alias, which resolves to the newest Opus. fallbackModel drops
# any entry missing from this list.
set_key availableModels '["claude-opus-5-6","claude-opus-5-5","claude-mythos-5-2","claude-fable-5-2","opus","sonnet","haiku"]'

# Fable is now a built-in /model row, so the custom-model slot that used to add
# it is cleared. Mythos has no row; reach it with --model claude-mythos-5-2.
unset_env_key ANTHROPIC_CUSTOM_MODEL_OPTION
unset_env_key ANTHROPIC_CUSTOM_MODEL_OPTION_NAME

# Default new sessions to Opus 5.6 rather than whatever the "opus" alias points
# at in future. /model overwrites this in ~/.claude/settings.json for the
# session; --model and ANTHROPIC_MODEL override for a single run.
set_key model '"claude-opus-5-6"'

# When Opus 5.6 is busy or unavailable, answer that turn with Opus 5.5; the
# next turn tries 5.6 again. --fallback-model overrides this for one session.
set_key fallbackModel '["claude-opus-5-5"]'

# Default new sessions to medium reasoning effort to trim thinking-token spend.
# /effort overwrites this in ~/.claude/settings.json; --effort and
# CLAUDE_CODE_EFFORT_LEVEL override for a single session. Accepts
# low/medium/high/xhigh (no "max").
set_key effortLevel '"medium"'

# Drop the Claude-Session URL trailer from commit messages. This zeroes out only
# the session link; the Co-Authored-By trailer (default-on, not stored here)
# stays. attribution.* is the current key -- includeCoAuthoredBy is deprecated.
set_nested_key attribution sessionUrl false

# The symlink from installer/symlinks.sh only lists the theme in /theme. This
# selects it; nono/claude-settings.json mirrors it for sandboxed sessions.
set_key theme '"custom:tokyo-night"'

# No local auto-memory files; nono/claude-settings.json mirrors this for
# sandboxed sessions, which can't read this file.
set_key autoMemoryEnabled false
