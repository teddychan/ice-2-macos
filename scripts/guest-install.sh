# Bash runner. run-debug.sh prepends the two volume paths and signed build pins.
set -euo pipefail
export LC_ALL=C PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH ZIPINFO ZIPINFOOPT UNZIP UNZIPOPT
umask 077
SECONDS=0
app='Ice 2 Debug.app'
bundle=com.dragonapp.ice.debug
if [[ ${1-} == --dry-run && $# == 1 ]]; then
  echo '/bin/bash /Volumes/QAINPUT/run.sh /Volumes/QAOUTPUT/result LABEL'
  echo 'Detach QAINPUT after a successful stage.'
  echo '/bin/bash ~/QA/LABEL/run.sh /Volumes/QAOUTPUT/result LABEL run'
  exit 0
fi

refuse() { echo 'Preflight refused' >&2; exit 2; }
[[ $# == 2 || ( $# == 3 && $3 == run ) ]] || refuse
label=$2
[[ $label =~ ^[A-Za-z0-9]+$ && ${#label} -le 255 ]] || refuse
work="$HOME/QA/$label"
phase=${3-stage}
entry=$0
if [[ $0 == scripts/guest-install.sh && ${ICE_VM_TEST-} == 1 ]]; then
  source scripts/vm-test-stubs.sh
  entry="$input/run.sh"
  if [[ $phase == run ]]; then entry="$work/run.sh"; fi
fi
[[ $1 == "$output/result" ]] || refuse
[[ $HOME == /* && $HOME != / && $(realpath "$HOME") == "$HOME" && ! -L "$HOME/QA" ]] || refuse
[[ $(realpath "$output") == "$output" && ! -L "$1" && ! -L "$0" ]] || refuse

# Only local disk media. Check mount points, not just directory existence.
mount | awk -v input="$input" -v output="$output" -v phase="$phase" '
  $3 == output && $1 ~ /^\/dev\/disk/ && !/read-only/ { writable++ }
  $3 == input && $1 ~ /^\/dev\/disk/ && /read-only/ { readonly++ }
  $3 ~ /^\/Volumes\// && $3 != input && $3 != output { extra++ }
  /\((smbfs|nfs|virtiofs|webdav|9p),/ { extra++ }
  END { exit !(writable == 1 && readonly == (phase == "stage") && !extra) }
' || refuse
if [[ $phase == stage ]]; then
  [[ $entry == "$input/run.sh" && $(realpath "$input") == "$input" ]] || refuse
  mkdir "$output/result" || refuse
else
  [[ $entry == "$work/run.sh" && ! -e $input && ! -L $input &&
     $(realpath "$work") == "$work" && -d $1 ]] || refuse
  [[ $(ls -1A "$work") == $'SHA256SUMS\npayload.zip\nrun.sh' ]] || refuse
  mkdir "$work/started" || refuse
fi

cd "$output/result"
set -C
step=preflight
status=failed
pid=null
evidence=
finish() {
  local code=$?
  trap - EXIT
  if [[ $code != 0 || $status == failed ]]; then
    status=failed
    (( code != 0 )) || code=1
  fi
  printf '%s %s %s\n' "$phase" "$step" "$status" > "$phase.log"
  printf '{"label":"%s","status":"%s","exit_code":%d,"elapsed_ms":%d,"step":"%s","pid":%s%s}\n' \
    "$label" "$status" "$code" "$((SECONDS * 1000))" "$step" "$pid" "$evidence" > result.json
  exit "$code"
}
if [[ $phase == run ]]; then
  [[ -f result.json && ! -L result.json && -s stage.log && ! -L stage.log &&
     $(plutil -extract label raw result.json) == "$label" &&
     $(plutil -extract status raw result.json) == staged ]] || refuse
  [[ ! -e stage.json && ! -L stage.json ]] || refuse
  mv result.json stage.json
fi
trap finish EXIT
# Never include tool diagnostics or user paths in exported evidence.
if [[ $0 != scripts/guest-install.sh ]]; then exec 2>/dev/null; fi
if [[ $phase == stage ]]; then
  mkdir -p "$HOME/QA"
  mkdir "$work" || refuse
  [[ $(realpath "$work") == "$work" ]] || refuse
  [[ $(ls -1 "$input") == $'SHA256SUMS\npayload.zip\nrun.sh' ]] || refuse
  for file in payload.zip run.sh SHA256SUMS; do
    [[ -f "$input/$file" && ! -L "$input/$file" ]] || refuse
  done
  bytes=$(stat -f %z "$input/payload.zip" "$input/run.sh" "$input/SHA256SUMS" | awk '{n+=$1} END {printf "%.0f",n}')
  (( bytes <= 2147483648 )) || refuse
  cp "$input/payload.zip" "$input/run.sh" "$input/SHA256SUMS" "$work/"
fi
step=manifest
(
  cd "$work" || exit 2
  for file in payload.zip run.sh SHA256SUMS; do
    [[ -f $file && ! -L $file ]] || exit 2
  done
  shasum -a 256 payload.zip run.sh | cmp -s - SHA256SUMS
) || refuse
manifest=$(cd "$work" && shasum -a 256 SHA256SUMS | awk '{print $1}')
evidence=',"manifest_sha256":"'$manifest'"'
if [[ $phase == stage ]]; then
  status=staged
  exit 0
fi
[[ $(plutil -extract manifest_sha256 raw stage.json) == "$manifest" ]] || refuse

# Only framework version links may redirect a lookup. Disallow parent hops
# even in chains, and never extract another entry through a link.
check_link() {
  local pattern='^Ice 2 Debug[.]app/Contents/Frameworks/[^/]+[.]framework/'
  [[ $1 =~ $pattern && -n $2 && $2 != /* && /$2/ != */../* && $2 != *[[:cntrl:]]* ]] || refuse
  framework=${BASH_REMATCH[0]}
}
step=archive
(
  cd "$work"
  unzip -Z1 payload.zip > names
  zipinfo -l payload.zip | awk 'NR>2 && $1 ~ /^[-dl]/ { print substr($1,1,1) }' > types
  paste types names > entries
  : > targets
  while IFS=$'\t' read -r type name; do
    [[ $type == [-dl] && ( $name == "$app/"* || $name == "__MACOSX/$app/"* ||
       $name == __MACOSX/ || $name == "__MACOSX/._$app" ) &&
       $name != *[[:cntrl:]]* && $name != *\\* && $name != *:* &&
       $name != *//* && /$name/ != */../* && /$name/ != */./* ]] || refuse
    if [[ $type == l ]]; then
      [[ $name != *[\*\?\[]* ]] || refuse
      target=$(unzip -p payload.zip "$name") || refuse
      check_link "$name" "$target"
      printf '%s\t%s\n' "$name" "$target" >> targets
    fi
  done < entries
  # Resolve chains such as Versions/Current/Resources against the listing.
  awk -F '\t' '
  FILENAME=="targets" {
    parent=$1; sub(/[^/]+$/, "", parent)
    links[tolower($1)]=tolower(parent $2)
    next
  }
  {
    path=tolower($2); sub(/\/$/, "", path)
    if (seen[path]++) exit 2
  } END {
    for (path in seen) {
      while (sub(/\/[^/]+$/, "", path)) if (path in links) exit 2
    }
    for (link in links) {
      dest=links[link]
      for (depth=0; depth<40; depth++) {
        prefix=dest
        while (!(prefix in links) && sub(/\/[^/]+$/, "", prefix)) {}
        if (!(prefix in links)) break
        dest=links[prefix] substr(dest, length(prefix)+1)
      }
      if (depth==40 || !(dest in seen)) exit 2
    }
  }' targets entries || refuse
  ditto -x -k payload.zip .
  find "$app" -type l -print0 > links
  while IFS= read -r -d '' link; do
    check_link "$link" "$(readlink "$link")"
    [[ -e $link && $(realpath "$link") == "$work/$framework"* ]] || refuse
  done < links
)
step=identity
path="$work/$app"
plist="$path/Contents/Info.plist"
binary="$path/Contents/MacOS/Ice 2 Debug"
codesign --verify --deep --strict "$path"
[[ $(plutil -extract CFBundleIdentifier raw "$plist") == "$bundle" &&
   $(plutil -extract CFBundleExecutable raw "$plist") == 'Ice 2 Debug' &&
   $(plutil -extract CFBundleShortVersionString raw "$plist") == "$expected_version" &&
   $(plutil -extract CFBundleVersion raw "$plist") == "$expected_build" &&
   $(plutil -extract DragonBuildChannel raw "$plist") == Debug ]] || exit 1
sha=$(cd "$path/Contents/MacOS" && shasum -a 256 'Ice 2 Debug' | awk '{print $1}')
cdhash=$(codesign -dvvv "$path" 2>&1 | awk -F= '$1=="CDHash" {print $2}')
[[ $sha == "$expected_sha" && $cdhash == "$expected_cdhash" ]] || exit 1
evidence+=$(printf ',"app":"~/QA/%s/%s","bundle":"%s","version":"%s","build":"%s","binary_sha256":"%s","cdhash":"%s"' \
  "$label" "$app" "$bundle" "$expected_version" "$expected_build" "$sha" "$cdhash")
step=launch
open -n "$path"
for attempt in {1..20}; do
  candidate=$(pgrep -x 'Ice 2 Debug' || true)
  if [[ $candidate =~ ^[1-9][0-9]*$ && $(ps -ww -p "$candidate" -o comm=) == "$binary" ]]; then
    pid=$candidate
    status=launched
    exit 0
  fi
  sleep 0.25
done
exit 1
