#!/usr/bin/env bash
# Rename rawprogram<N>_<feature>_<product>.xml -> <product>_<feature>_rawprogram<N>.xml
# and copy the shared rawprogram2/5 into every wlan/wwan set, then remove them.
# patch0-5.xml are identical for all products and are left untouched.
# Re-run after each build: create_artifacts_package.sh does not clean the folder,
# so when fresh rawprogram<N>_*.xml exist, every renamed *_rawprogram<N>.xml left
# from a previous run is deleted first; only this build's files remain afterwards.
# PCAT/QUTS discovers files with "*rawprogram*.xml" / "*patch*.xml", so new names still match.
set -euo pipefail

# Default: the directory the script is run from; a relative or absolute path also works
DIR=${1:-.}
if [ ! -d "$DIR" ]; then
    echo "Usage: $0 [artifacts_dir]   (default: current directory)"
    exit 1
fi
cd "$DIR"
echo "Working in: $PWD"

# vega_plus must come before vega for prefix matching
PRODUCTS="vega_plus idp4490 greenwich tomcat soho vega m15"
SHARED_FILES="rawprogram2.xml rawprogram5.xml"

new_name() {
    local f=$1 lun rest feat="" prod="" extra="" p
    [[ $f =~ ^rawprogram([0-9])_(.+)\.xml$ ]] || return 1
    lun=${BASH_REMATCH[1]}
    rest=${BASH_REMATCH[2]}
    if [[ $rest =~ ^(wlan|wwan)_(.+)$ ]]; then
        feat=${BASH_REMATCH[1]}
        rest=${BASH_REMATCH[2]}
    fi
    for p in $PRODUCTS; do
        if [[ $rest == "$p" || $rest == "${p}_"* ]]; then
            prod=$p
            extra=${rest#"$p"}
            extra=${extra#_}
            break
        fi
    done
    [ -n "$prod" ] || return 1
    if [ -n "$feat" ] && [ -n "$extra" ]; then
        feat="${feat}_${extra}"
    elif [ -n "$extra" ]; then
        feat=$extra
    fi
    echo "${prod}_${feat}_rawprogram${lun}.xml"
}

shopt -s nullglob
FRESH=(rawprogram[0-9]_*.xml)
if [ "${#FRESH[@]}" -eq 0 ]; then
    echo "Nothing to rename (no rawprogram<N>_*.xml)."
    exit 0
fi

for s in $SHARED_FILES; do
    [ -f "$s" ] || { echo "ERROR: missing shared file $s"; exit 1; }
done

# Drop renamed files from previous builds so stale sets do not linger
OLD=(*_rawprogram[0-9].xml)
if [ "${#OLD[@]}" -gt 0 ]; then
    rm -f -- "${OLD[@]}"
    echo "removed ${#OLD[@]} renamed files from previous build"
fi

declare -A SETS=()
declare -A HAS5=()
skipped=0

for f in "${FRESH[@]}"; do
    if ! n=$(new_name "$f"); then
        echo "SKIP (unknown pattern): $f"
        skipped=$((skipped + 1))
        continue
    fi
    mv -f "$f" "$n"
    echo "$f -> $n"
    set_prefix=${n%_rawprogram[0-9].xml}
    if [[ $set_prefix =~ _(wlan|wwan)$ ]]; then
        SETS[$set_prefix]=1
        [[ $n == *_rawprogram5.xml ]] && HAS5[$set_prefix]=1
    fi
done

for set_prefix in $(printf '%s\n' "${!SETS[@]}" | sort); do
    for s in $SHARED_FILES; do
        [ "$s" = rawprogram5.xml ] && [ -n "${HAS5[$set_prefix]:-}" ] && continue
        cp -p "$s" "${set_prefix}_${s}"
    done
    echo "$set_prefix: shared files copied"
done

rm -f $SHARED_FILES
echo "removed shared files: $SHARED_FILES"
[ "$skipped" -eq 0 ] || echo "WARNING: $skipped file(s) kept with old names (unknown pattern), see SKIP above"
