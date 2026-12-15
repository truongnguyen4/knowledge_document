#!/usr/bin/env bash
# Create the VIP digest of a firmware package with PCAT and sign it in the docker of a source tree.
# No device needed. Next step: flash_edl.sh <product> <artifacts_dir>
set -euo pipefail

usage() {
    cat <<USAGE
Usage: $(basename "$0") <product> <artifacts_dir> [options]

  product         e.g. m15_wwan (a wrong name lists the products of the package)
  artifacts_dir   folder with the images and rawprogram XML files

Options:
  --keep-factory  digest for a flash with --keep-factory
  --src <tree>    source tree used to sign: la3, la5 or a path
                  (default: the tree that contains artifacts_dir)

Output: <artifacts_dir>/edl_<product>[_keep_factory]/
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

# Source trees for --src la3 and --src la5
SOURCE_LA3=~/srcs_2/4490_LA3_user
SOURCE_LA5=~/srcs_1/4490_LA5_userdebug

# Set SOURCE_TREE and DOCKER_IMAGE
find_source_tree() {
    local start_docker
    case "$SOURCE_TREE" in
        la3) SOURCE_TREE=$SOURCE_LA3 ;;
        la5) SOURCE_TREE=$SOURCE_LA5 ;;
        "")
            SOURCE_TREE=$ARTIFACTS
            while [ "$SOURCE_TREE" != / ] && [ ! -d "$SOURCE_TREE/build_scripts" ]; do
                SOURCE_TREE=$(dirname "$SOURCE_TREE")
            done
            ;;
    esac
    start_docker="$SOURCE_TREE/build_scripts/start_docker.sh"
    [ -f "$start_docker" ] || die "no source tree for $ARTIFACTS, use --src la3 or --src la5"
    SOURCE_TREE=$(realpath "$SOURCE_TREE")

    DOCKER_IMAGE=$(grep -oE 'aosp-qcm4490[a-z0-9-]*-build-env' "$start_docker" | tail -1) ||
        die "no docker image name in $start_docker"
}

create_digest() {
    rm -f "$WORK_DIR/DigestsToSign.bin.elf"
    # -ERASE, -RESET and -SLOT must be the same as in flash_edl.sh
    run_pcat digest.log -DIGEST -DIGESTTYPE VIP -DIGESTHEADERTYPE ELF \
        -BUILD "$ARTIFACTS" -OUT "$WORK_DIR" -MEMORYTYPE UFS \
        -RAWPROG "$RAWPROG" -PATCHPROG "$PATCHPROG" \
        -ERASE FALSE -RESET TRUE -SLOT 0
}

# Copy the digest to <tree>/artifacts_package, sign it there in place, move it back as .mbn.
# sign_secure_boot_images.sh only runs in docker (it needs /aosp).
# A digest already in the tree is kept aside and put back.
sign_digest() {
    local digest="$SOURCE_TREE/artifacts_package/DigestsToSign.bin.elf"

    if [ -e "$digest" ]; then mv "$digest" "$digest.bak"; fi
    cp "$WORK_DIR/DigestsToSign.bin.elf" "$digest"

    if docker run --rm -e USER_ID="$(id -u)" -e GROUP_ID="$(id -g)" \
        -v "$SOURCE_TREE":/aosp -v "$HOME":/home/aosp_builder -w /aosp "$DOCKER_IMAGE" \
        env DL_SECURE_BOOT_SIGN=true ./build_scripts/sign_secure_boot_images.sh vipdigests; then
        mv "$digest" "$WORK_DIR/DigestsToSign.bin.mbn"
    else
        rm "$digest"
    fi
    if [ -e "$digest.bak" ]; then mv "$digest.bak" "$digest"; fi

    is_digest_signed || die "signing failed, see the output above"
}

ARGS=() KEEP_FACTORY=false SOURCE_TREE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --keep-factory) KEEP_FACTORY=true; shift ;;
        --src) SOURCE_TREE=${2:?--src needs la3, la5 or a path}; shift 2 ;;
        -*) usage ;;
        *) ARGS+=("$1"); shift ;;
    esac
done
[ "${#ARGS[@]}" -eq 2 ] || usage
PRODUCT=${ARGS[0]}
ARTIFACTS=${ARGS[1]}

step "Prepare $PRODUCT"
prepare_package
find_source_tree

step "Create VIP digest"
create_digest

if is_digest_signed; then
    step "Digest unchanged and already signed, skip signing"
else
    step "Sign digest in $SOURCE_TREE ($DOCKER_IMAGE)"
    sign_digest
fi
echo "Done: signed digest in $WORK_DIR"
