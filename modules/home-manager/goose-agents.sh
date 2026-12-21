# shellcheck shell=bash
# Installs cadre's goose teammates as goose subagents: <dir>/<id>.md, as real files
# (goose won't read a symlinked agent file). The state file holds the hash of each file
# cadre wrote: an unchanged one is cadre's to replace or remove, a changed one the user's.
# Usage: cadre-goose-agents <agents dir> <source dir> <state file>

dir=$1
src=$2
state=$3

hash_of() { sha256sum <"$1" | cut -d' ' -f1; }

if [ -f "$state" ]; then
  while read -r sum name; do
    case "$name" in
    "" | */* | .*) continue ;;
    esac
    [ -f "$dir/$name" ] && [ ! -L "$dir/$name" ] || continue
    if [ "$(hash_of "$dir/$name")" = "$sum" ]; then
      rm -f -- "$dir/$name"
    else
      echo "cadre: $dir/$name was changed since cadre wrote it; keeping it." >&2
    fi
  done <"$state"
fi

written=()
for file in "$src"/*.md; do
  [ -e "$file" ] || continue
  name=$(basename "$file")
  target="$dir/$name"
  # Identical content is cadre's own, such as after an interrupted activation.
  if { [ -e "$target" ] || [ -L "$target" ]; } && ! { [ ! -L "$target" ] && cmp -s "$file" "$target"; }; then
    echo "cadre: $target exists and isn't cadre's; teammate not installed as a goose subagent." >&2
    continue
  fi
  mkdir -p "$dir"
  install -m 0644 "$file" "$target"
  written+=("$(hash_of "$target") $name")
done

if [ "${#written[@]}" -eq 0 ]; then
  rm -f -- "$state"
  exit 0
fi
mkdir -p "$(dirname "$state")"
tmp=$(mktemp "$state.XXXXXX")
printf '%s\n' "${written[@]}" >"$tmp"
mv -f "$tmp" "$state"
