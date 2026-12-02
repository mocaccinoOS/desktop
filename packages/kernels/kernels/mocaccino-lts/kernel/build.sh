#!/bin/bash
set -euo pipefail

PACKAGE_VERSION=${PACKAGE_VERSION%\+*}
MAJOR_VERSION=$(awk -F. '{print $1"."$2}' <<< "$PACKAGE_VERSION")
mkdir -p output/boot
pushd "${KERNEL_TYPE}"

echo "Compiler version check:"
${CC:-gcc} --version
echo "---"

MAKE_ARGS=(
    CC="${CC}"
    HOSTCC="${HOSTCC}"
    HOSTCXX="${HOSTCXX}"
    KBUILD_BUILD_VERSION="$PACKAGE_VERSION-Mocaccino"
)

# Parallel make buries the first error under other jobs' output.
# On failure, rerun single-threaded (only rebuilds what failed) to show it, then abort.
if ! make -j"$(nproc --ignore=1)" "${MAKE_ARGS[@]}"; then
    echo "=== KERNEL BUILD FAILED: rerunning with -j1 to show the first error ===" >&2
    make -j1 V=1 "${MAKE_ARGS[@]}" 2>&1 | tail -n 60 || true
    echo "=== aborting: no artifact will be produced ===" >&2
    exit 1
fi

# $ARCH can't be amd64 here, x86_64 is used here
if [ "$ARCH" == "amd64" ]; then
  ARCH="x86_64"
fi

# Verify the build really produced a kernel before packaging anything
test -f vmlinux                     || { echo "ERROR: vmlinux missing" >&2; exit 1; }
test -f "arch/${ARCH}/boot/bzImage" || { echo "ERROR: bzImage missing" >&2; exit 1; }

DEST="../output/boot/kernel-${KERNEL_PREFIX}-${ARCH}-${PACKAGE_VERSION}-${SUFFIX}"
if [[ -L "arch/${ARCH}/boot/bzImage" ]]; then
   cp -rfv "$(readlink -f "arch/${ARCH}/boot/bzImage")" "$DEST"
else
   cp -rfv "arch/${ARCH}/boot/bzImage" "$DEST"
fi

test -s "$DEST" || { echo "ERROR: output kernel image is empty" >&2; exit 1; }

# Strip debug info now so the builder image layer stays small.
# -p keeps timestamps so later make steps (modules_install) don't rebuild.
du -sh .
# Per-object strip stays non-fatal (as before); vmlinux strip must succeed.
find . -type f \( -name '*.o' -o -name '*.ko' \) \
  -not -path './scripts/*' -not -path './tools/*' \
  -print0 | xargs -0 -r -P"$(nproc)" -n64 strip --strip-debug -p || \
  echo "Warning: some objects could not be stripped, continuing"
strip --strip-debug -p vmlinux
du -sh .