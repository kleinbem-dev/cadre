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
trap 'rm -f "$tmp"' EXIT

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

if has_state; then
  # Previously declared, now not: an extension goes whole (cadre added it); any
  # other key only while it still holds the old value, so the user's own edits stay.
  # shellcheck disable=SC2016 # jq variables, not shell ones
  jq -r --slurpfile new "$declared" '
    def gone($p): ($new[0] | try getpath($p) catch null) == null;
    ((.extensions // {}) | keys[] | ["extensions", .] | select(gone(.)) | "whole\t\(tojson)"),
    (paths(type != "object") as $p
      | select(($p | all(type == "string")) and gone($p))
      | select(($p[0] == "extensions" and ($p | length) > 1 and gone($p[0:2])) | not)
      | "leaf\t\($p | tojson)\t\(getpath($p) | tojson)")
  ' "$state" | while IFS=$'\t' read -r kind path old; do
    # yq has no getpath: `["a","b"]` becomes `.["a"]["b"]`.
    expr=$(jq -r 'map("[\(tojson)]") | "." + join("")' <<<"$path")
    if [ "$kind" = leaf ]; then
      current=$(yq -o json -I0 "$expr" "$tmp" | jq -cS .)
      [ "$current" = "$(jq -cS . <<<"$old")" ] || continue
    fi
    yq -i -P "del($expr)" "$tmp"
    # Drop maps the removal left empty, up to the top level.
    parent=$(jq -c '.[:-1]' <<<"$path")
    while [ "$parent" != "[]" ]; do
      expr=$(jq -r 'map("[\(tojson)]") | "." + join("")' <<<"$parent")
      [ "$(yq -o json -I0 "$expr" "$tmp")" = "{}" ] || break
      yq -i -P "del($expr)" "$tmp"
      parent=$(jq -c '.[:-1]' <<<"$parent")
    done
  done
fi

# The rename replaces a symlinked config itself, not the file it points to. The
# file stays 0600 (mktemp): Goose's own keys can hold extension env values.
mv -f "$tmp" "$config"
trap - EXIT

if [ -n "$state" ]; then
  mkdir -p "$(dirname "$state")"
  cp -f "$declared" "$state"
  chmod 0644 "$state"
fi
