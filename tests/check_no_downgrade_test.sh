#!/bin/sh

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SCRIPT="$ROOT/scripts/check_no_downgrade.py"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT HUP INT TERM

FAILURES=0

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    FAILURES=$((FAILURES + 1))
}

pass() {
    printf 'ok: %s\n' "$*"
}

setup_repo() {
    git -C "$WORK" init -q
    git -C "$WORK" config user.email test@example.com
    git -C "$WORK" config user.name Test
    mkdir -p "$WORK/packages/apps/foo"
    mkdir -p "$WORK/packages/buildbases"
}

commit_baseline() {
    git -C "$WORK" add -A
    git -C "$WORK" commit -qm "baseline: $1"
}

# Run the checker against the working tree and assert its exit status.
# The internal comparator is forced so the test never depends on portage.
expect_status() {
    description=$1
    expected=$2
    set +e
    output=$(cd "$WORK" && CHECK_NO_DOWNGRADE_NO_PORTAGE=1 "$SCRIPT" HEAD 2>&1)
    status=$?
    set -e
    if [ "$status" -ne "$expected" ]; then
        fail "$description: expected exit $expected, got $status"
        printf '%s\n' "$output" >&2
        return
    fi
    pass "$description"
}

write_definition() {
    version=$1
    cat >"$WORK/packages/apps/foo/definition.yaml" <<EOF
category: "apps"
name: "foo"
version: $version
EOF
}

definition_case() {
    description=$1
    old=$2
    new=$3
    expected=$4

    write_definition "$old"
    commit_baseline "$description"
    write_definition "$new"
    expect_status "$description" "$expected"
    git -C "$WORK" checkout -q -- .
}

write_collection() {
    version=$1
    cat >"$WORK/packages/buildbases/collection.yaml" <<EOF
packages:
  - &X
    name: "X"
    category: "buildbase"
    version: $version
    real_category: "layers"
  - !!merge <<: *X
    real_category: "layers"
    name: "qt"
    version: $version
EOF
}

collection_case() {
    description=$1
    old=$2
    new=$3
    expected=$4

    write_collection "$old"
    commit_baseline "$description"
    write_collection "$new"
    expect_status "$description" "$expected"
    git -C "$WORK" checkout -q -- .
}

setup_repo

# A normal `+N` rebuild is fine.
definition_case "rebuild bump" "2.4.6+27" "2.4.6+28" 0

# A reset to a newer upstream release is fine, even though it drops +N.
definition_case "upstream reset" "153.8.0+2" "153.9.0" 0

# A reset to a newer Gentoo revision is fine.
definition_case "gentoo revision reset" "46.0-r1+75" "46.0-r2" 0
definition_case "gentoo revision bump to r4" "10.2.3+16" "10.2.3-r4" 0

# The first revision is fine.
definition_case "first revision" "7.2.18-r1" "7.2.18-r1+1" 0

# Dropping the rebuild counter without moving the base forward is a downgrade.
definition_case "counter rollback, same base" "1.2.3+5" "1.2.3+4" 1

# Moving the base backwards is always a downgrade, even with a bigger +N.
definition_case "base downgrade" "1.2.3+1" "1.2.2+9" 1

# Pre-release releases order before the release itself.
definition_case "release replaces pre-release" "1.2.3_pre1+4" "1.2.3" 0
definition_case "pre-release after release" "1.2.3+4" "1.2.3_pre1" 1

# Collection entries are checked by name.
collection_case "collection bump" "26.12+1" "26.12+2" 0
collection_case "collection downgrade" "26.12+2" "26.12+1" 1

# A clean tree has nothing to compare.
git -C "$WORK" checkout -q -- .
set +e
clean_output=$(cd "$WORK" && CHECK_NO_DOWNGRADE_NO_PORTAGE=1 "$SCRIPT" HEAD 2>&1)
clean_status=$?
set -e
if [ "$clean_status" -eq 0 ] && printf '%s' "$clean_output" | grep -q "checked 0 version"; then
    pass "clean tree"
else
    fail "clean tree: expected exit 0 and no versions checked, got $clean_status"
    printf '%s\n' "$clean_output" >&2
fi

if [ "$FAILURES" -ne 0 ]; then
    printf '%d test(s) failed\n' "$FAILURES" >&2
    exit 1
fi

printf 'all check_no_downgrade tests passed\n'
