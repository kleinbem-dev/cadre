# shellcheck shell=bash
# cadre-goose-merge CONFIG DECLARED: enforce the declared keys in Goose's config.yaml.
# Goose rewrites that file itself, so it stays a real file: declared keys are
# deep-merged over it (lists replaced) and every other key is left alone.
config=$1
declared=$2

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
  yq -P '.' "$declared" >"$tmp"
fi

# The rename replaces a symlinked config itself, not the file it points to. The
# file stays 0600 (mktemp): Goose's own keys can hold extension env values.
mv -f "$tmp" "$config"
trap - EXIT
