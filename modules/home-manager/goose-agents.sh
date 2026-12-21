# shellcheck shell=bash
# Installs cadre's goose teammates as goose subagents: <dir>/<id>.md, as real files
# (goose won't read a symlinked agent file). The state file lists what cadre wrote,
# so dropped teammates go again; a user's own file of the same name is left alone.
# Usage: cadre-goose-agents <agents dir> <source dir> <state file>

dir=$1
src=$2
state=$3

if [ -f "$state" ]; then
  while IFS= read -r name; do
    case "$name" in
    "" | */* | .*) continue ;;
    esac
    rm -f -- "$dir/$name"
  done <"$state"
fi

written=()
for file in "$src"/*.md; do
  [ -e "$file" ] || continue
  name=$(basename "$file")
  if [ -e "$dir/$name" ] || [ -L "$dir/$name" ]; then
    echo "cadre: $dir/$name exists and isn't cadre's; teammate not installed as a goose subagent." >&2
    continue
  fi
  mkdir -p "$dir"
  install -m 0644 "$file" "$dir/$name"
  written+=("$name")
done

if [ "${#written[@]}" -eq 0 ]; then
  rm -f -- "$state"
  exit 0
fi
mkdir -p "$(dirname "$state")"
tmp=$(mktemp "$state.XXXXXX")
printf '%s\n' "${written[@]}" >"$tmp"
mv -f "$tmp" "$state"
