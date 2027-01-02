#!/bin/sh
# Usage in a fresh GitLab job: sh ci/inputs.sh node [desktop ...]
# Only checked tarballs are unpacked. Credentials never enter the Docker context.
set -eu
[ "$CI_API_V4_URL" = https://git.vmp.ir/api/v4 ] || exit 1
: "${CI_JOB_TOKEN:?}" "${CI_PROJECT_ID:?}"
dest=/tmp/bisim-inputs
mkdir -p "$dest"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
download() {
  if command -v node >/dev/null; then
    node -e '
      const {pipeline} = require("node:stream/promises");
      fetch(process.argv[1], {redirect:"error", headers:{"JOB-TOKEN":process.env.CI_JOB_TOKEN},signal:AbortSignal.timeout(120000)})
        .then(r=>{if(!r.ok)throw Error("HTTP "+r.status);return pipeline(r.body,require("node:fs").createWriteStream(process.argv[2]))})
    ' "$1" "$2"
  elif command -v python3 >/dev/null; then
    python3 -c '
import os, shutil, sys, urllib.request as u
client = u.build_opener(type("NoRedirect",(u.HTTPRedirectHandler,),{"redirect_request":lambda *args:None})())
request = u.Request(sys.argv[1],headers={"JOB-TOKEN":os.environ["CI_JOB_TOKEN"]})
with client.open(request,timeout=120) as res, open(sys.argv[2],"wb") as out:
    shutil.copyfileobj(res,out)
' "$1" "$2"
  else
    wget -T 120 -q --header="JOB-TOKEN: $CI_JOB_TOKEN" -O "$2" "$1"
  fi
}
for group do
  row=$(awk -v id="$group" '$1==id {print $2,$3}' ci/inputs.lock)
  [ -n "$row" ] || { echo "Unknown input $group" >&2; exit 1; }
  hash=${row% *}
  count=${row#* }
  base="$CI_API_V4_URL/projects/$CI_PROJECT_ID/packages/generic/build-inputs/$(printf %.20s "$hash")"
  echo "Preparing $group ($count parts)"
  : > "$work/data.tar"
  n=0
  while [ "$n" -lt "$count" ]; do
    file=$(printf '%s-%03d.part' "$group" "$n")
    download "$base/$file" "$work/part" || download "$base/$file" "$work/part"
    cat "$work/part" >> "$work/data.tar"
    n=$((n+1))
  done
  rm -f "$work/part"
  echo "$hash  $work/data.tar" | sha256sum -c -
  tar -xf "$work/data.tar" -C "$dest"
  rm -f "$work/data.tar"
done
