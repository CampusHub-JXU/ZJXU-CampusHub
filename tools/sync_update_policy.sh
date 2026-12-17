#!/usr/bin/env bash
set -euo pipefail
set +x

tag="${TAG:?TAG is required}"
policy_file="${POLICY_FILE:?POLICY_FILE is required}"
base_url=https://download.fhfanshu.xyz
work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT
curl_args=(-fsSL --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 20 --max-time 180)

python3 - "${tag}" "${policy_file}" <<'PY'
import json, sys
tag, path = sys.argv[1], sys.argv[2]
data = json.load(open(path, encoding="utf-8"))
assert data.get("schemaVersion") == 1, f"Unexpected schemaVersion: {data.get('schemaVersion')}"
assert data.get("releaseTag") == tag, f"update-policy.json releaseTag ({data.get('releaseTag')}) != {tag}"
PY

for abi in arm64-v8a armeabi-v7a; do
  name="JXU-CampusHub-${tag}-${abi}.apk"
  curl --head "${curl_args[@]}" "${base_url}/${tag}/${name}" >/dev/null
done

case "${DRY_RUN:-true}" in
  true) exit 0 ;;
  false) ;;
  *) exit 1 ;;
esac

endpoint="https://${R2_ACCOUNT_ID:?Missing R2 account}.r2.cloudflarestorage.com"
aws s3 cp "${policy_file}" "s3://${R2_BUCKET:?Missing R2 bucket}/update-policy.json" \
  --endpoint-url "${endpoint}" --content-type application/json \
  --cache-control 'public, max-age=60' --only-show-errors
curl "${curl_args[@]}" --output "${work_dir}/public-policy.json" \
  "${base_url}/update-policy.json?cb=$(date +%s)"
cmp "${policy_file}" "${work_dir}/public-policy.json"
for attempt in 1 2 3 4 5 6; do
  if curl "${curl_args[@]}" --output "${work_dir}/public-policy.json" "${base_url}/update-policy.json" &&
    cmp -s "${policy_file}" "${work_dir}/public-policy.json"; then
    echo "Verified live update-policy.json for ${tag}"
    exit 0
  fi
  [ "${attempt}" = 6 ] || sleep 15
done
echo 'Client policy URL did not return the published policy' >&2
exit 1
