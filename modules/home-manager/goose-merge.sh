# shellcheck shell=bash
# cadre-goose-merge CONFIG DECLARED [STATE]: enforce the declared keys in Goose's config.yaml.
# Goose rewrites that file itself, so it stays a real file: declared keys are
# deep-merged over it (lists replaced) and every other key is left alone.
# STATE keeps the last declared keys, so the ones no longer declared are removed.
config=$1
declared=$2
state=${3:-}

has_state() { [ -n "$state" ] && [ -s "$state" ]; }

# Nothing declared now or before: leave Goose's file alone, don't create one.
if [ "$(jq -c . "$declared")" = "{}" ] && ! has_state; then
  exit 0
fi

mkdir -p "$(dirname "$config")"
tmp=$(mktemp "$(dirname "$config")/.cadre-goose.XXXXXX")
trap 'rm -f "$tmp" "$tmp.retire"' EXIT

if [ -s "$config" ] && yq -e 'type == "!!map"' "$config" >/dev/null 2>&1; then
  # Declared keys win, except an extension's `enabled`: Goose's own toggle is kept,
  # off as well as on (so no `//`, which reads false as missing).
  # shellcheck disable=SC2016 # yq variables, not shell ones
  yq eval-all -P '
    select(fi == 0) as $old
    | select(fi == 1) as $new
    | ($old * $new)
    | with(select(.extensions != null);
        .extensions |= with_entries(.key as $k
          | with(select(($old.extensions[$k].enabled | tag) == "!!bool");
              .value.enabled = $old.extensions[$k].enabled)))
  ' "$config" "$declared" >"$tmp"
else
  # Not a YAML map: keep it for the user to look at, unless it is empty or a dangling link.
  if [ -s "$config" ]; then
    mv -f "$config" "$config.invalid"
  fi
  yq -P -o yaml '.' "$declared" >"$tmp"
fi

# Write STATE (JSON) via a temp file and a rename, so it is never half-written.
write_state() {
  local new
  new=$(mktemp "$(dirname "$state")/.goose-declared.XXXXXX")
  cat >"$new"
  chmod 0644 "$new"
  mv -f "$new" "$state"
}

if [ -n "$state" ]; then
  mkdir -p "$(dirname "$state")"
fi

if has_state; then
  # Previously declared, now not: an extension goes whole (cadre added it); any
  # other key (empty maps too) only while it still holds the old value, so the
  # user's own edits stay. A key declared as null is still declared.
  # shellcheck disable=SC2016 # jq variables, not shell ones
  jq -r --slurpfile new "$declared" '
    def declared($p): try ($new[0] | getpath($p[:-1]) | type == "object" and has($p[-1])) catch false;
    ((.extensions // {}) | keys[] | ["extensions", .] | select(declared(.) | not) | "whole\t\(tojson)"),
    (paths(type != "object" or . == {}) as $p
      | select(($p | all(type == "string")) and (declared($p) | not))
      | select(($p[0] == "extensions" and ($p | length) > 1 and (declared($p[0:2]) | not)) | not)
      | "leaf\t\($p | tojson)\t\(getpath($p) | tojson)")
  ' "$state" >"$tmp.retire"
  # Until config.yaml is replaced, the state owns both the old and the new keys,
  # so an interrupted activation still knows what to remove next time.
  jq -s '.[0] * .[1]' "$state" "$declared" | write_state
  # Read values with jq: yq fails on a path through a map that became a list. The
  # wrapper keeps that apart from a null value: {"v": value}, or {} for no path.
  value_at() { yq -o json -I0 . "$tmp" | jq -cS --argjson p "$1" 'try {v: getpath($p)} catch {}'; }
  while IFS=$'\t' read -r kind path old; do
    if [ "$kind" = leaf ]; then
      [ "$(value_at "$path")" = "$(jq -cS '{v: .}' <<<"$old")" ] || continue
    fi
    # yq has no delpaths for a JSON path: `["a","b"]` becomes `.["a"]["b"]`.
    expr=$(jq -r 'map("[\(tojson)]") | "." + join("")' <<<"$path")
    yq -i -P "del($expr)" "$tmp"
    # Drop maps the removal left empty, up to the top level.
    parent=$(jq -c '.[:-1]' <<<"$path")
    while [ "$parent" != "[]" ] && [ "$(value_at "$parent")" = '{"v":{}}' ]; do
      expr=$(jq -r 'map("[\(tojson)]") | "." + join("")' <<<"$parent")
      yq -i -P "del($expr)" "$tmp"
      parent=$(jq -c '.[:-1]' <<<"$parent")
    done
  done <"$tmp.retire"
  rm -f "$tmp.retire"
fi

# The rename replaces a symlinked config itself, not the file it points to. The
# file stays 0600 (mktemp): Goose's own keys can hold extension env values.
mv -f "$tmp" "$config"
trap - EXIT

if [ -n "$state" ]; then
  if [ "$(jq -c . "$declared")" = "{}" ]; then
    # Nothing owned any more: later activations leave config.yaml alone.
    rm -f "$state"
  else
    write_state <"$declared"
  fi
fi
