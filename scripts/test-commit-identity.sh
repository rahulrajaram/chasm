#!/bin/sh
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SOURCE_GATE=$ROOT/scripts/check-commit-identity.sh
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT HUP INT TERM
REPO=$WORK/repo
mkdir -p "$REPO/scripts"
cp "$SOURCE_GATE" "$REPO/scripts/check-commit-identity.sh"
chmod 0755 "$REPO/scripts/check-commit-identity.sh"
GATE=$REPO/scripts/check-commit-identity.sh
git -C "$REPO" init -q -b main
git -C "$REPO" config user.name 'Rahul Rajaram'
git -C "$REPO" config user.email 'rahulrajaram@users.noreply.github.com'

# The released object passes, but a subsequent bad commit on it must fail.
release=0a33ba2e697ff8900b9f59c14e005a2cadd474eb
git -C "$REPO" fetch -q "$ROOT" "$release"
git -C "$REPO" branch release-fixture "$release"
GITHUB_EVENT_NAME=push "$GATE" >/dev/null
bad_child=$(printf 'identity regression fixture\n' |
    GIT_AUTHOR_EMAIL=untrusted@example.invalid git -C "$REPO" commit-tree \
        "$release^{tree}" -p "$release")
git -C "$REPO" branch invalid-child "$bad_child"
if output=$(GITHUB_EVENT_NAME=push "$GATE" 2>&1); then
    echo "test-commit-identity: release exception also accepted a bad descendant" >&2
    exit 1
fi
printf '%s\n' "$output" | grep -Fx "  $(git -C "$REPO" rev-parse --short=12 "$bad_child")" >/dev/null
git -C "$REPO" branch -D invalid-child >/dev/null

printf 'base\n' >"$REPO/base.txt"
git -C "$REPO" add base.txt
git -C "$REPO" commit -q -m base
BASE=$(git -C "$REPO" rev-parse HEAD)
ORIGINAL_BASE=$BASE

git -C "$REPO" switch -q -c pr
printf 'valid head\n' >"$REPO/head.txt"
git -C "$REPO" add head.txt
git -C "$REPO" commit -q -m valid-head
HEAD_SHA=$(git -C "$REPO" rev-parse HEAD)

make_test_merge() {
    merge_tree=$(git -C "$REPO" rev-parse "$1^{tree}")
    printf 'GitHub pull request test merge\n' |
        GIT_AUTHOR_NAME='Rahul Rajaram' GIT_AUTHOR_EMAIL='untrusted@example.invalid' \
            GIT_COMMITTER_NAME='GitHub' GIT_COMMITTER_EMAIL='noreply@github.com' \
            git -C "$REPO" commit-tree "$merge_tree" -p "$BASE" -p "$1"
}

TEST_MERGE=$(make_test_merge "$HEAD_SHA")
git -C "$REPO" update-ref refs/heads/pr "$TEST_MERGE"
git -C "$REPO" checkout -q pr
GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/42/merge GITHUB_SHA="$TEST_MERGE" \
    CHASM_PR_BASE_SHA="$BASE" CHASM_PR_HEAD_SHA="$HEAD_SHA" "$GATE" >/dev/null
if output=$(GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/42/merge GITHUB_SHA="$TEST_MERGE" \
    CHASM_PR_BASE_SHA="$BASE" CHASM_PR_HEAD_SHA="$BASE" "$GATE" 2>&1); then
    echo "test-commit-identity: accepted event SHAs that do not match the test merge parents" >&2
    exit 1
fi
case "$output" in *"parents do not match"*) ;; *)
    echo "test-commit-identity: mismatched merge parents did not fail closed" >&2
    exit 1
    ;;
esac

if output=$(GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/pr GITHUB_SHA="$TEST_MERGE" \
    CHASM_PR_BASE_SHA='' CHASM_PR_HEAD_SHA='' "$GATE" 2>&1); then
    echo "test-commit-identity: failed to detect a disallowed non-PR test merge" >&2
    exit 1
fi
test_merge_short=$(git -C "$REPO" rev-parse --short=12 "$TEST_MERGE")
case "$output" in *"$test_merge_short"*) ;; *)
    echo "test-commit-identity: non-PR run did not identify the bad merge commit" >&2
    exit 1
    ;;
esac

printf 'invalid real PR commit\n' >>"$REPO/head.txt"
git -C "$REPO" add head.txt
GIT_AUTHOR_NAME='Rahul Rajaram' GIT_AUTHOR_EMAIL='untrusted@example.invalid' \
    GIT_COMMITTER_NAME='Rahul Rajaram' GIT_COMMITTER_EMAIL='untrusted@example.invalid' \
    git -C "$REPO" commit -q -m invalid-pr-parent
INVALID_PARENT=$(git -C "$REPO" rev-parse HEAD)
TEST_MERGE=$(make_test_merge "$INVALID_PARENT")
git -C "$REPO" update-ref refs/heads/pr "$TEST_MERGE"
git -C "$REPO" checkout -q pr
if output=$(GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/42/merge GITHUB_SHA="$TEST_MERGE" \
    CHASM_PR_BASE_SHA="$BASE" CHASM_PR_HEAD_SHA="$INVALID_PARENT" "$GATE" 2>&1); then
    echo "test-commit-identity: failed to detect an invalid real PR parent" >&2
    exit 1
fi
invalid_parent_short=$(git -C "$REPO" rev-parse --short=12 "$INVALID_PARENT")
case "$output" in *"$invalid_parent_short"*) ;; *)
    echo "test-commit-identity: invalid real PR parent was not identified" >&2
    exit 1
    ;;
esac

git -C "$REPO" checkout -q main
printf 'invalid real base commit\n' >>"$REPO/base.txt"
git -C "$REPO" add base.txt
GIT_AUTHOR_NAME='Rahul Rajaram' GIT_AUTHOR_EMAIL='untrusted@example.invalid' \
    GIT_COMMITTER_NAME='Rahul Rajaram' GIT_COMMITTER_EMAIL='untrusted@example.invalid' \
    git -C "$REPO" commit -q -m invalid-base-parent
INVALID_BASE=$(git -C "$REPO" rev-parse HEAD)
BASE=$INVALID_BASE
git -C "$REPO" checkout -q -B pr "$HEAD_SHA"
TEST_MERGE=$(make_test_merge "$HEAD_SHA")
git -C "$REPO" update-ref refs/heads/pr "$TEST_MERGE"
git -C "$REPO" checkout -q pr
if output=$(GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/42/merge GITHUB_SHA="$TEST_MERGE" \
    CHASM_PR_BASE_SHA="$INVALID_BASE" CHASM_PR_HEAD_SHA="$HEAD_SHA" "$GATE" 2>&1); then
    echo "test-commit-identity: failed to detect an invalid real PR base" >&2
    exit 1
fi
invalid_base_short=$(git -C "$REPO" rev-parse --short=12 "$INVALID_BASE")
case "$output" in *"$invalid_base_short"*) ;; *)
    echo "test-commit-identity: invalid real PR base was not identified" >&2
    exit 1
    ;;
esac

git -C "$REPO" checkout -q -B side "$ORIGINAL_BASE"
printf 'side branch\n' >"$REPO/side.txt"
git -C "$REPO" add side.txt
git -C "$REPO" commit -q -m valid-side
git -C "$REPO" checkout -q -B pr "$HEAD_SHA"
GIT_AUTHOR_NAME='Rahul Rajaram' GIT_AUTHOR_EMAIL='untrusted@example.invalid' \
    GIT_COMMITTER_NAME='Rahul Rajaram' GIT_COMMITTER_EMAIL='untrusted@example.invalid' \
    git -C "$REPO" merge --no-ff -q side -m invalid-real-merge
INVALID_MERGE=$(git -C "$REPO" rev-parse HEAD)
BASE=$ORIGINAL_BASE
TEST_MERGE=$(make_test_merge "$INVALID_MERGE")
git -C "$REPO" update-ref refs/heads/pr "$TEST_MERGE"
git -C "$REPO" checkout -q pr
if output=$(GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/42/merge GITHUB_SHA="$TEST_MERGE" \
    CHASM_PR_BASE_SHA="$ORIGINAL_BASE" CHASM_PR_HEAD_SHA="$INVALID_MERGE" "$GATE" 2>&1); then
    echo "test-commit-identity: failed to detect a similarly named real merge" >&2
    exit 1
fi
invalid_merge_short=$(git -C "$REPO" rev-parse --short=12 "$INVALID_MERGE")
case "$output" in *"$invalid_merge_short"*) ;; *)
    echo "test-commit-identity: real merge ancestor was not identified" >&2
    exit 1
    ;;
esac

echo "test-commit-identity: verified merge-ref exclusion and rejection of invalid PR, base, and real-merge history"
