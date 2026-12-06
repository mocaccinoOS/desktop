#!/bin/bash
# Set compiler FIRST
export CC=gcc-${GCC_VERSION}
export CXX=g++-${GCC_VERSION}
export HOSTCC=gcc-${GCC_VERSION}
export HOSTCXX=g++-${GCC_VERSION}

set -ex
PACKAGE_VERSION=${PACKAGE_VERSION%\+*}
wget -q https://cdn.kernel.org/pub/linux/kernel/v${PACKAGE_VERSION:0:1}.x/${KERNEL_TYPE}-${PACKAGE_VERSION}.tar.xz -O kernel.tar.xz
tar xvJf kernel.tar.xz
mv ${KERNEL_TYPE}-${PACKAGE_VERSION} ${KERNEL_TYPE}
cp -rfv mocaccino-$ARCH.config ${KERNEL_TYPE}/.config

# Fetch and apply Gentoo kernel patches
# Remove experimental patches (5xxx series) by setting ENABLE_EXPERIMENTAL_PATCHES to false
echo "Fetching and applying Gentoo kernel patches for version ${PACKAGE_VERSION}..."
ENABLE_EXPERIMENTAL_PATCHES=false bash fetch-gentoo-patches.sh

cd ${KERNEL_TYPE}

# --- Apply Bug 220484 patch ---
# PATCH_FILE="../patches/0001-net-ipv4-route-reset-fi-broadcast.patch"
# if [ -f "$PATCH_FILE" ]; then
#     echo "Applying network regression fix (Bug 220484)..."
#     patch -p1 < "$PATCH_FILE"
# else
#     echo "Warning: Patch file not found: $PATCH_FILE"
# fi

# --- Apply additional custom patches ---
apply_custom_patches() {
    local patch_dir="$1"
    if [ ! -d "$patch_dir" ]; then
        return 0
    fi

    local found=0 applied=0 failed=0
    for patch in "$patch_dir"/*.patch; do
        [ -f "$patch" ] || continue
        found=$((found + 1))
        echo "Applying custom patch: $(basename "$patch")"
        if patch -p1 < "$patch"; then
            applied=$((applied + 1))
        else
            echo "Warning: Failed to apply $(basename "$patch"), continuing..."
            failed=$((failed + 1))
        fi
    done

    if [ $found -gt 0 ]; then
        echo "Custom patches from $patch_dir: $applied applied, $failed failed (out of $found total)"
    fi
}

# apply_custom_patches "../patches"

# Verify compiler before config generation
echo "=== Compiler Check ==="
${CC} --version
echo "======================"

# Clean any cached compiler detection
make clean

make olddefconfig
touch /etc/passwd
chmod 644 /etc/passwd
echo "root:x:0:0:root:/root:/bin/sh" > /etc/passwd
