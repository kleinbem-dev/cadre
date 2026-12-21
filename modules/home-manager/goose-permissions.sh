# shellcheck shell=bash
# cadre-goose-permissions FILE DECLARED STATE: enforce declared tool permissions in
# Goose's permission.yaml, which Goose also writes ("always allow" answers). A declared
# tool is moved to its level; every other entry is left alone. STATE keeps the last
# declared ones, so a tool no longer declared leaves the level cadre put it in.
file=$1
declared=$2
state=$3

if [ "$(jq -c . "$declared")" = "{}" ] && [ ! -s "$state" ]; then
  exit 0
fi

mkdir -p "$(dirname "$file")"
# Goose takes this lock (flock) for its own read, change and write of the file.
exec 9>"$file.lock"
flock 9

old='{}'
if [ -s "$file" ]; then
  if yq -e 'type == "!!map"' "$file" >/dev/null 2>&1; then
    old=$(yq -o json -I0 '.' "$file")
  else
    mv -f "$file" "$file.invalid"
  fi
fi
# A damaged state only costs the retirement of dropped tools, not the activation.
previous='{}'
if [ -s "$state" ] && ! previous=$(jq -ce 'objects' "$state" 2>/dev/null); then
  previous='{}'
fi

tmp=$(mktemp "$(dirname "$file")/.cadre-permission.XXXXXX")
mkdir -p "$(dirname "$state")"
stateTmp=$(mktemp "$state.XXXXXX")
trap 'rm -f "$tmp" "$stateTmp"' EXIT

# Goose needs all three lists in a section it reads; a `user` or a level of a shape
# goose can't read either is replaced. Should the merge still fail, the file stays.
# shellcheck disable=SC2016 # jq variables, not shell ones
if ! jq -n --argjson old "$old" --argjson new "$(jq -c . "$declared")" --argjson prev "$previous" '
  def levels: ["always_allow", "ask_before", "never_allow"];
  (if ($old.user | type) == "object" then $old.user else {} end) as $user
  | (reduce levels[] as $l ($user; .[$l] = ((.[$l] | arrays // []) | map(select(type == "string")))))
  | reduce ($prev | to_entries[] | select((.value | IN(levels[])) and $new[.key] == null)) as $gone (.;
      .[$gone.value] |= map(select(. != $gone.key)))
  | reduce ($new | to_entries[]) as $e (.;
      reduce levels[] as $l (.; .[$l] |= map(select(. != $e.key)))
      | .[$e.value] += [$e.key])
  | $old + {user: .}
' | yq -P -o yaml '.' >"$tmp"; then
  echo "cadre: couldn't merge goose.permissions into $file; left it as it was." >&2
  exit 0
fi

if [ -e "$file" ]; then
  chmod --reference="$file" "$tmp" 2>/dev/null || chmod 0600 "$tmp"
else
  chmod 0600 "$tmp"
fi
# Both are staged before either is replaced, so a failed write changes neither.
jq -c . "$declared" >"$stateTmp"
mv -f "$tmp" "$file"
if [ "$(jq -c . "$declared")" = "{}" ]; then
  rm -f -- "$state"
else
  mv -f "$stateTmp" "$state"
fi
