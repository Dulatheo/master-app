# Files from outside the repository: a design from Claude Design (a zip or a folder, into
# .orch/runs/<id>/design/) and a bug's attachments (files, zips or folders, into attachments/).
# Only known file types are taken, nothing is run, and a zip may not write outside its folder.

DESIGN_TYPES="png jpg jpeg webp pdf html css svg json md"
ATTACH_TYPES="png jpg jpeg webp pdf txt log json md"
DESIGN_MAX_KB=51200

import_design() { # <zip-or-folder>
  import_files "$1" "$RUN_DIR/design" "$DESIGN_TYPES" design
}

# import_attachments <path...>: a file is copied as it is; a zip or a folder is unpacked into a
# folder of its own name.
import_attachments() {
  local src name ext
  for src in "$@"; do
    name=$(basename "$src")
    if [ -f "$src" ] && ! unzip -tqq "$src" >/dev/null 2>&1; then
      ext=$(printf '%s' "${name##*.}" | tr '[:upper:]' '[:lower:]')
      case " $ATTACH_TYPES " in *" $ext "*) ;; *) die "$src: attachments are $ATTACH_TYPES, or a zip or folder of them" ;; esac
      [ ! -L "$src" ] || die "$src is a symbolic link; not using it"
      [ "$(du -sk "$src" | cut -f1)" -le $DESIGN_MAX_KB ] || die "$src is over the $DESIGN_MAX_KB KB limit"
      mkdir -p "$RUN_DIR/attachments"
      cp "$src" "$RUN_DIR/attachments/$name"
      log "attachment: $name"
    else
      import_files "$src" "$RUN_DIR/attachments/${name%.zip}" "$ATTACH_TYPES" attachment
    fi
  done
}

# import_files <zip-or-folder> <dest> <types> <label>
import_files() {
  local src=$1 dest=$2 types=$3 label=$4 ext patterns="" size count
  rm -rf "$dest"; mkdir -p "$dest"
  if [ -d "$src" ]; then
    for ext in $types; do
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
    for ext in $types; do patterns="$patterns *.$ext"; done
    # -C: patterns ignore case. Exit code 11 only means no file matched a pattern.
    set -f
    unzip -qq -C -o "$src" $patterns -x '__MACOSX/*' '*/._*' -d "$dest" || [ $? = 11 ]
    set +f
  fi
  if [ -n "$(find "$dest" -type l)" ]; then rm -rf "$dest"; die "$src contains symbolic links; not using it"; fi
  size=$(du -sk "$dest" | cut -f1)
  if [ "$size" -gt $DESIGN_MAX_KB ]; then rm -rf "$dest"; die "$src unpacks to ${size} KB, over the $DESIGN_MAX_KB KB limit"; fi
  count=$(find "$dest" -type f | wc -l | tr -d ' ')
  [ "$count" -gt 0 ] || { rm -rf "$dest"; die "$src has no $label files ($types)"; }

  log "$label: $count file(s) from $src"
  (cd "$dest" && find . -type f | sed 's|^\./|  |' | sort) >&2
  choose "Use these $label files?" y || { rm -rf "$dest"; die "$label files rejected"; }
}

# Design and attachment images, absolute paths, one per line.
design_images() {
  local dir
  for dir in "$RUN_DIR/design" "$RUN_DIR/attachments"; do
    [ -d "$dir" ] || continue
    find "$dir" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) | sort
  done
}

# "## Design" and "## Attachments" prompt sections listing the files, or nothing without them.
design_list() {
  if [ -d "$RUN_DIR/design" ]; then
    printf '\n## Design\n\nThe design is in these files (repository-relative). Read every image and the exported markup before you answer:\n\n'
    find "$RUN_DIR/design" -type f | sort | sed "s|^$REPO_ROOT/|- |"
  fi
  if [ -d "$RUN_DIR/attachments" ]; then
    printf '\n## Attachments\n\nThe reporter attached these files (repository-relative). Read every one before you answer:\n\n'
    find "$RUN_DIR/attachments" -type f | sort | sed "s|^$REPO_ROOT/|- |"
  fi
}
