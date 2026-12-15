#!/usr/bin/env bash
# Flash a full firmware package to a device in EDL mode (USB 05c6:9008) with PCAT.
# The product cannot be detected in EDL, so it must be given.
# All user data on the device is erased.
set -euo pipefail

usage() {
    cat <<USAGE
Usage: $(basename "$0") <product> [signed|not-signed] <artifacts_dir> [options]

  product         e.g. m15_wwan (a wrong name lists the products of the package)
  signed          secure device: flash with the digest made by sign_edl_digest.sh (default)
  not-signed      non-secure device: flash directly
  artifacts_dir   folder with the images and rawprogram XML files

Options:
  --keep-factory  do not overwrite factory, dlpersist, dlconfig, enterprise, dlaux
                  (signed: the digest must be created with --keep-factory too)
  -S <serial>     device serial, needed when several devices are in EDL
USAGE
    exit 1
}

# ---- Same block in sign_edl_digest.sh and flash_edl.sh: change both ----
# A secure device rejects the flash when the XML list or its order differs from the digest.

die() { echo "ERROR: $*" >&2; exit 1; }
step() { echo; echo "=== $*"; }

# create_rawprogram0 <original xml> <new xml>
# Make the flash erase all user data: metadata.img is already in the XML, and Android
# formats /data at boot when userdata starts with zeros.
# The file is only written when it changes, so check_digest can compare its date.
create_rawprogram0() {
    local xml
    xml=$(sed '/label="userdata"/{
        s/filename=""/filename="zeros_5sectors.bin"/
        s/num_partition_sectors="0"/num_partition_sectors="5"/
        s/size_in_KB="0"/size_in_KB="20.0"/
        s/sparse="true"/sparse="false"/
    }' "$1")
    grep -q 'filename="zeros_5sectors.bin" label="userdata" num_partition_sectors="5"' <<< "$xml" ||
        die "unexpected userdata entry in $1"
    if $KEEP_FACTORY; then
        xml=$(grep -vE 'label="(factory|dlpersist|dlconfig|enterprise|dlaux)"' <<< "$xml")
    fi
    [ "$xml" = "$(cat "$2" 2> /dev/null)" ] || echo "$xml" > "$2"
}

# Rename the XML files, check the package and set:
#   WORK_DIR              digest and logs
#   PROGRAMMER            firehose programmer
#   RAWPROG, PATCHPROG    XML lists for PCAT
#   FILES                 every file used by the flash
prepare_package() {
    local raw=() patch=() i file image
    [ -d "$ARTIFACTS" ] || die "artifacts dir not found: $ARTIFACTS"
    ARTIFACTS=$(realpath "$ARTIFACTS")
    PROGRAMMER="$ARTIFACTS/xbl_s_devprg_ns.melf"
    WORK_DIR="$ARTIFACTS/edl_$PRODUCT"
    if $KEEP_FACTORY; then WORK_DIR+="_keep_factory"; fi

    "$(dirname "$(realpath "$0")")/rename_rawprogram_xml.sh" "$ARTIFACTS"
    [ -f "$ARTIFACTS/${PRODUCT}_rawprogram0.xml" ] ||
        die "unknown product $PRODUCT, available:" \
            $(ls "$ARTIFACTS" | grep -oP '.+_(wlan|wwan)(?=_rawprogram0\.xml$)')
    mkdir -p "$WORK_DIR"

    for i in {0..5}; do
        raw+=("$ARTIFACTS/${PRODUCT}_rawprogram$i.xml")
        patch+=("$ARTIFACTS/patch$i.xml")
    done
    create_rawprogram0 "${raw[0]}" "$WORK_DIR/${PRODUCT}_rawprogram0.xml"
    raw[0]="$WORK_DIR/${PRODUCT}_rawprogram0.xml"

    FILES=("$PROGRAMMER" "${raw[@]}" "${patch[@]}")
    for image in $(grep -oshP 'filename="\K[^"]+' "${raw[@]}" | sort -u); do
        FILES+=("$ARTIFACTS/$image")
    done
    for file in "${FILES[@]}"; do
        [ -f "$file" ] || die "missing: $file"
    done

    RAWPROG=$(IFS=';'; echo "${raw[*]}")
    PATCHPROG=$(IFS=';'; echo "${patch[*]}")
}

# run_pcat <log name> <pcat args...>
run_pcat() {
    local log="$WORK_DIR/$1"
    shift
    pcat "$@" < /dev/null 2>&1 | tee "$log" && grep -q DEVICE_NO_ERROR "$log" ||
        die "pcat failed, see $log"
}

# True when DigestsToSign.bin.mbn is the signed copy of DigestsToSign.bin.elf
is_digest_signed() {
    local unsigned="$WORK_DIR/DigestsToSign.bin.elf"
    local signed="$WORK_DIR/DigestsToSign.bin.mbn"
    local header=232 # ELF header + 3 program headers, rewritten when signing
    [ -f "$unsigned" ] && [ -f "$signed" ] &&
        cmp -s -i $header -n $(($(stat -Lc %s "$unsigned") - header)) "$unsigned" "$signed" &&
        grep -qai datalogic "$signed"
}
# ---- End of the same block ----

# The digest must be signed and not older than any file of the flash.
check_digest() {
    local file
    is_digest_signed || die "no signed digest in $WORK_DIR, run sign_edl_digest.sh first"
    for file in "${FILES[@]}"; do
        [ ! "$file" -nt "$WORK_DIR/DigestsToSign.bin.elf" ] ||
            die "$(basename "$file") is newer than the digest, run sign_edl_digest.sh again"
    done
}

# Set SERIAL to the only device in EDL.
# Read from sysfs: "pcat -devices" is slow and can return an old list.
find_device() {
    local serials=() usb
    for usb in /sys/bus/usb/devices/*; do
        [ "$(cat "$usb/idVendor" "$usb/idProduct" 2> /dev/null | xargs)" = "05c6 9008" ] || continue
        serials+=("$(sed -nE 's/.*_SN:([0-9A-Fa-f]+).*/\1/p' "$usb/product")")
    done
    case ${#serials[@]} in
        0) die "no device in EDL mode" ;;
        1) SERIAL=${serials[0]} ;;
        *) die "several devices in EDL, choose one with -S: ${serials[*]}" ;;
    esac
}

# Stop PCAT and QUTS (its background service) left from an earlier run. PCAT starts a new QUTS.
# QUTS can hang after a USB device is unplugged, then it no longer sees the device in EDL.
PCAT_PROCESSES='^pcat|^QUTS$' # pcat, PCATApp (GUI), QUTS; not the root QUTSService

stop_pcat() {
    local pids
    pids=$(pgrep -i "$PCAT_PROCESSES" | xargs) || return 0
    echo "Stop PCAT/QUTS still running: PID $pids"
    kill $pids 2> /dev/null || true
    for _ in {1..10}; do
        sleep 0.5
        pgrep -i "$PCAT_PROCESSES" > /dev/null || return 0
    done
    pkill -KILL -i "$PCAT_PROCESSES" || true
}

flash() {
    local vip=()
    if [ "$MODE" = signed ]; then
        # PCAT ignores the signed digest when -CHAINEDDIGEST is not given
        vip=(-SIGNEDDIGEST "$WORK_DIR/DigestsToSign.bin.mbn"
            -CHAINEDDIGEST "$WORK_DIR/ChainedTableOfDigests.bin")
    fi
    # -ERASE FALSE: PCAT erases the whole flash by default.
    # -ERASE, -RESET and -SLOT must be the same as in sign_edl_digest.sh
    run_pcat flash.log -PLUGIN SD -DEVICE "$SERIAL" \
        -BUILD "$ARTIFACTS" -DEVICEPROG "$PROGRAMMER" -MEMORYTYPE UFS -FLAVOR asic \
        -RAWPROG "$RAWPROG" -PATCHPROG "$PATCHPROG" "${vip[@]}" \
        -ERASE FALSE -RESET TRUE -SLOT 0
}

ARGS=() KEEP_FACTORY=false SERIAL=""
while [ $# -gt 0 ]; do
    case "$1" in
        --keep-factory) KEEP_FACTORY=true; shift ;;
        -S) SERIAL=${2:?-S needs a serial}; shift 2 ;;
        -*) usage ;;
        *) ARGS+=("$1"); shift ;;
    esac
done
case ${#ARGS[@]} in
    2) MODE=signed ;;
    3) MODE=${ARGS[1]} ;;
    *) usage ;;
esac
PRODUCT=${ARGS[0]}
ARTIFACTS=${ARGS[-1]}
[[ $MODE == signed || $MODE == not-signed ]] || usage

step "Prepare $PRODUCT"
prepare_package
if [ "$MODE" = signed ]; then check_digest; fi

step "Flash $PRODUCT ($MODE, keep-factory=$KEEP_FACTORY)"
if [ -z "$SERIAL" ]; then find_device; fi
stop_pcat
flash
echo "Done: $PRODUCT flashed to $SERIAL"
