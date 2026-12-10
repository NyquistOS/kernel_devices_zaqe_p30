#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Copyright (C) 2026 The NyquistOS Project
#
# Assembles the ZAQE P30 kernel in the layout of device/zaqe/p30-kernel:
#
#   Image.gz                     kernel image
#   dtb/mt6765-zaqe-p30.dtb      SoC device tree, in a DT table
#   dtbo.img                     LK overlay, in a DT table
#   kernel.config                config of the kernel build
#   modules/<partition>/*.ko     modules, split by partition
#   modules/<partition>/modules.load[.recovery]
#
# Do not run directly; run the dist target (see BUILD.bazel):
#   tools/bazel run ... //devices/zaqe/p30:zaqe_p30_dist -- --dest_dir=<dir>
#
# The module lists of this package decide which module goes to which
# partition and in which order it is loaded:
#   modules.vendor_ramdisk           vendor_ramdisk, loaded by first stage init
#   modules.vendor_ramdisk.recovery  vendor_ramdisk, loaded in recovery
#   modules.vendor_dlkm              vendor_dlkm, loaded by second stage init
#   modules.vendor_dlkm.noload       vendor_dlkm, loaded on demand
#   modules.system_dlkm              system_dlkm (GKI modules)
# Every module comes from the kernel build, stripped of debug info and
# signed. A module without a signature is an error: the kernel would refuse
# to load it.

set -euo pipefail

die() {
  echo "dist: $*" >&2
  exit 1
}

declare -a build_files=()
lists_dir= config= dtb= dtbo= dest_dir=

current=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build) current=$1 ;;
    --lists) lists_dir=$(dirname "$2"); shift; current= ;;
    --config) config=$2; shift; current= ;;
    --dtb) dtb=$2; shift; current= ;;
    --dtbo) dtbo=$2; shift; current= ;;
    --dest_dir) dest_dir=$2; shift; current= ;;
    --dest_dir=*) dest_dir=${1#--dest_dir=}; current= ;;
    --*) die "unknown option $1" ;;
    *)
      [[ "$current" == --build ]] || die "unexpected argument $1"
      build_files+=("$1")
      ;;
  esac
  shift
done

[[ -n "$dest_dir" ]] || die "usage: tools/bazel run //devices/zaqe/p30:zaqe_p30_dist -- --dest_dir=<dir>"
for v in lists_dir config dtb dtbo; do
  [[ -n "${!v}" ]] || die "missing --$v"
done

# Relative paths are relative to where `bazel run` was invoked.
if [[ "$dest_dir" != /* && -n "${BUILD_WORKING_DIRECTORY:-}" ]]; then
  dest_dir="$BUILD_WORKING_DIRECTORY/$dest_dir"
fi

# Index the build outputs by file name.
declare -A ko=()
image=
for f in "${build_files[@]}"; do
  case "$f" in
    *.ko)
      name=$(basename "$f")
      if [[ -n "${ko[$name]:-}" && "${ko[$name]}" != "$f" ]]; then
        die "$name is built twice: ${ko[$name]} and $f"
      fi
      ko[$name]=$f
      ;;
    */Image.gz) image=$f ;;
  esac
done
[[ -n "$image" ]] || die "no Image.gz in the kernel build"

read_list() {
  grep -v '^[[:space:]]*\(#\|$\)' "$lists_dir/$1" || true
}

# Kernel, config and device trees.
mkdir -p "$dest_dir/dtb"
rm -f "$dest_dir/dtb/"*.dtb "$dest_dir/dtbo.img"
install -m 0644 "$image" "$dest_dir/Image.gz"
install -m 0644 "$config" "$dest_dir/kernel.config"
install -m 0644 "$dtb" "$dest_dir/dtb/$(basename "$dtb")"
install -m 0644 "$dtbo" "$dest_dir/dtbo.img"

# Modules.
is_signed() { # module
  [[ "$(tail -c 28 "$1")" == "~Module signature appended~" ]]
}
copy_modules() { # partition list...
  local partition=$1 list name src
  shift
  local out="$dest_dir/modules/$partition"
  rm -rf "$out"
  mkdir -p "$out"
  for list in "$@"; do
    for name in $(read_list "$list"); do
      [[ -e "$out/$name" ]] && continue
      src=${ko[$name]:-}
      [[ -n "$src" ]] || die "$name ($list) is not built"
      is_signed "$src" || die "$name ($list) is not signed: $src"
      install -m 0644 "$src" "$out/$name"
    done
  done
}
copy_modules vendor_ramdisk modules.vendor_ramdisk modules.vendor_ramdisk.recovery
copy_modules vendor_dlkm modules.vendor_dlkm modules.vendor_dlkm.noload
copy_modules system_dlkm modules.system_dlkm

write_load() { # list file
  read_list "$1" > "$2"
  chmod 0644 "$2"
}
write_load modules.vendor_ramdisk "$dest_dir/modules/vendor_ramdisk/modules.load"
write_load modules.vendor_ramdisk.recovery "$dest_dir/modules/vendor_ramdisk/modules.load.recovery"
write_load modules.vendor_dlkm "$dest_dir/modules/vendor_dlkm/modules.load"
write_load modules.system_dlkm "$dest_dir/modules/system_dlkm/modules.load"

# The private key must never leave the build.
if grep -rlq -- "PRIVATE KEY" "$dest_dir"; then
  die "a private key ended up in $dest_dir: $(grep -rl -- "PRIVATE KEY" "$dest_dir" | head -1)"
fi
if gzip -dc "$dest_dir/Image.gz" | grep -q -- "PRIVATE KEY"; then
  die "a private key ended up in $dest_dir/Image.gz"
fi

echo "dist: ZAQE P30 kernel written to $dest_dir"
