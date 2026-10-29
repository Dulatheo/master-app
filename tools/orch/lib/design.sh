# Design files from Claude Design: a zip or a folder, copied into .orch/runs/<id>/design/.
# The input comes from outside the repository, so only known file types are taken, nothing is
# run, and a zip may not write outside the design folder.

DESIGN_TYPES="png jpg jpeg webp pdf html css svg json md"
DESIGN_MAX_KB=51200

# import_design <zip-or-folder>
import_design() {
  local src=$1 dest="$RUN_DIR/design" ext patterns="" size count
  rm -rf "$dest"; mkdir -p "$dest"
  if [ -d "$src" ]; then
    for ext in $DESIGN_TYPES; do
      (cd "$src" && find . -type f -iname "*.$ext" ! -path '*/__MACOSX/*' ! -name '._*') | while IFS= read -r file; do
        mkdir -p "$dest/$(dirname "$file")"
        cp "$src/$file" "$dest/$file"
      done
    done
  else
    unzip -tqq "$src" >/dev/null 2>&1 || die "$src is neither a folder nor a valid zip"
    if unzip -Z1 "$src" | grep -Eq '^/|(^|/)\.\.(/|$)'; then
      rm -rf "$dest"; die "$src has paths outside its own folder (absolute or ..); not unpacking it"
    fi
    # The sizes the zip declares, checked before anything is written; the size of what was
    # actually unpacked is checked again below.
    size=$(unzip -l "$src" | tail -n 1 | awk '{ print int($1 / 1024) }')
    if [ "$size" -gt $DESIGN_MAX_KB ]; then
      rm -rf "$dest"; die "$src would unpack to ${size} KB, over the $DESIGN_MAX_KB KB limit; not unpacking it"
    fi
    for ext in $DESIGN_TYPES; do patterns="$patterns *.$ext"; done
    # -C: patterns ignore case. Exit code 11 only means no file matched a pattern.
    set -f
    unzip -qq -C -o "$src" $patterns -x '__MACOSX/*' '*/._*' -d "$dest" || [ $? = 11 ]
    set +f
  fi
  if [ -n "$(find "$dest" -type l)" ]; then rm -rf "$dest"; die "$src contains symbolic links; not using it"; fi
  size=$(du -sk "$dest" | cut -f1)
  if [ "$size" -gt $DESIGN_MAX_KB ]; then rm -rf "$dest"; die "$src unpacks to ${size} KB, over the $DESIGN_MAX_KB KB limit"; fi
  count=$(find "$dest" -type f | wc -l | tr -d ' ')
  [ "$count" -gt 0 ] || { rm -rf "$dest"; die "$src has no design files ($DESIGN_TYPES)"; }

  log "design: $count file(s) from $src"
  (cd "$dest" && find . -type f | sed 's|^\./|  |' | sort) >&2
  choose "Use these design files?" y || { rm -rf "$dest"; die "design files rejected"; }
}

# Design images, absolute paths, one per line.
design_images() {
  [ -d "$RUN_DIR/design" ] || return 0
  find "$RUN_DIR/design" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) | sort
}

# A "## Design" prompt section listing the files, or nothing without a design.
design_list() {
  [ -d "$RUN_DIR/design" ] || return 0
  printf '\n## Design\n\nThe design is in these files (repository-relative). Read every image and the exported markup before you answer:\n\n'
  find "$RUN_DIR/design" -type f | sort | sed "s|^$REPO_ROOT/|- |"
}
