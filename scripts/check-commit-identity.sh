#!/bin/sh
umask 022
set -eu

# Commit identity gate: the maintainer's commits use a GitHub noreply address.
#
# Every commit whose author or committer name is the maintainer's must use
# rahulrajaram@users.noreply.github.com or the ID+rahulrajaram form, for new
# public commits. Other contributors'
# identities are not checked. Needs the full history: CI checks out with
# fetch-depth 0, and a shallow clone fails rather than passing on a partial
# view.

cd "$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"

fail() {
    echo "check-commit-identity: $*" >&2
    exit 1
}

[ "$(git rev-parse --is-shallow-repository)" = false ] ||
    fail "shallow clone; fetch the full history (fetch-depth: 0)"

excluded_test_merge=
if [ "${GITHUB_EVENT_NAME:-}" = pull_request ]; then
    pull_number=${GITHUB_REF#refs/pull/}
    pull_number=${pull_number%/merge}
    case "${GITHUB_REF:-}" in
        refs/pull/*/merge) ;;
        *) fail "pull_request event does not identify a GitHub merge ref" ;;
    esac
    case "$pull_number" in
        ''|*[!0-9]*) fail "pull_request merge ref number is malformed" ;;
    esac
    [ -n "${GITHUB_SHA:-}" ] && [ -n "${CHASM_PR_BASE_SHA:-}" ] && [ -n "${CHASM_PR_HEAD_SHA:-}" ] ||
        fail "pull_request merge identity inputs are incomplete"
    [ "$(git rev-parse HEAD)" = "$GITHUB_SHA" ] ||
        fail "checked-out commit does not match the GitHub pull_request test merge"
    for commit in "$GITHUB_SHA" "$CHASM_PR_BASE_SHA" "$CHASM_PR_HEAD_SHA"; do
        case "$commit" in
            *[!0-9a-f]*|'') fail "pull_request merge identity contains a malformed commit id" ;;
        esac
        [ "$(git cat-file -t "$commit" 2>/dev/null || true)" = commit ] ||
            fail "pull_request merge identity references an unavailable commit"
    done
    parents=$(git rev-list --parents -n 1 "$GITHUB_SHA")
    set -- $parents
    [ "$#" -eq 3 ] && [ "$1" = "$GITHUB_SHA" ] &&
        [ "$2" = "$CHASM_PR_BASE_SHA" ] && [ "$3" = "$CHASM_PR_HEAD_SHA" ] ||
        fail "GitHub pull_request test merge parents do not match the event base and head"
    excluded_test_merge=$GITHUB_SHA
fi

bad=$(git log --all --format='%H%x09%an%x09%ae%x09%cn%x09%ce' | awk -F '\t' -v excluded="$excluded_test_merge" '
    function maintainer(name) { n = tolower(name); return n == "rahul rajaram" || n == "rahulrajaram" }
    function noreply(email) { return email ~ /^([0-9]+\+)?rahulrajaram@users\.noreply\.github\.com$/ }
    # Keep the published v0.1.1 squash commit and tag intact.
    $1 == "0a33ba2e697ff8900b9f59c14e005a2cadd474eb" { next }
    $1 == excluded { next }
    (maintainer($2) && !noreply($3)) || (maintainer($4) && !noreply($5)) { print substr($1, 1, 12) }
')

if [ -n "$bad" ]; then
    echo "check-commit-identity: maintainer commits without the GitHub noreply address:" >&2
    printf '  %s\n' $bad >&2
    exit 1
fi
echo "check-commit-identity: ok"
