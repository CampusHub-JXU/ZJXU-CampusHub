#!/usr/bin/env bash
# Publish update-policy.json from a released tag to the R2 bucket root.
#
# The client resolves the mandatory-update policy as R2 root -> EdgeOne ->
# GitHub raw, so the R2 copy is the one that actually takes effect. Shipping
# the policy in the repository alone (or in the release folder) is not enough:
# it must land at the bucket root, and only once the APKs it points at are
# downloadable, otherwise older clients get locked out with nothing to install.
#
# Run from the root of the checked-out public tree that was built and published,
# so the policy that goes live is byte-for-byte the one the build gate approved.
#
# Env:
#   TAG                      vX.Y.Z whose policy should go live (required)
#   R2_ACCOUNT_ID            Cloudflare account id (required)
#   R2_BUCKET                bucket name (required)
#   R2_DOWNLOAD_BASE_URL     public base url (default https://download.fhfanshu.xyz)
#   AWS_ACCESS_KEY_ID        R2 access key (required)
#   AWS_SECRET_ACCESS_KEY    R2 secret key (required)
#   DRY_RUN                  true -> validate only, no upload
set -euo pipefail
set +x

tag="${TAG:?TAG is required (vX.Y.Z)}"
base_url="${R2_DOWNLOAD_BASE_URL:-https://download.fhfanshu.xyz}"
base_url="${base_url%/}"
dry_run="${DRY_RUN:-false}"

fail() {
  echo "::error::update-policy publish aborted: $1" >&2
  exit 1
}

if ! [[ "${tag}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  fail "tag must look like vX.Y.Z, got: ${tag}"
fi
if ! [[ "${base_url}" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~/-]*)?$ ]]; then
  fail "R2_DOWNLOAD_BASE_URL is not a plain https URL"
fi

for tool in aws curl jq sha256sum; do
  command -v "${tool}" >/dev/null 2>&1 || fail "required tool is unavailable: ${tool}"
done

work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT

policy_file="update-policy.json"
pubspec_file="pubspec.yaml"
[ -f "${policy_file}" ] || fail "update-policy.json is missing from the checked-out tree"
[ -f "${pubspec_file}" ] || fail "pubspec.yaml is missing from the checked-out tree"

jq -e . "${policy_file}" >/dev/null 2>&1 || fail "update-policy.json is not valid JSON"

policy_tag="$(jq -r '.releaseTag // empty' "${policy_file}")"
[ "${policy_tag}" = "${tag}" ] || fail "policy releaseTag ${policy_tag:-<missing>} does not match ${tag}"

policy_floor="$(jq -r '.minSupportedVersionCode // empty' "${policy_file}")"
[[ "${policy_floor}" =~ ^[0-9]+$ ]] || fail "minSupportedVersionCode is missing or not an integer"

version_full="$(sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+\+[0-9]+)[[:space:]]*$/\1/p' "${pubspec_file}" | head -1)"
[ -n "${version_full}" ] || fail "cannot parse versionName+versionCode from pubspec.yaml at ${tag}"
app_version="${version_full%%+*}"
app_code="${version_full##*+}"
[ "v${app_version}" = "${tag}" ] || fail "pubspec at ${tag} says ${app_version}, expected ${tag#v}"

declare -A abi_offset=( [armeabi-v7a]=1000 [arm64-v8a]=2000 )
if [ "${policy_floor}" -gt "${app_code}" ]; then
  fail "policy floor ${policy_floor} is ahead of build ${app_code} (${app_version})"
fi
for abi in armeabi-v7a arm64-v8a; do
  abi_floor="$(jq -r --arg abi "${abi}" '.minSupportedVersionCodeByAbi[$abi] // empty' "${policy_file}")"
  [[ "${abi_floor}" =~ ^[0-9]+$ ]] || fail "minSupportedVersionCodeByAbi.${abi} is missing or not an integer"
  expected=$(( app_code + ${abi_offset[$abi]} ))
  if [ "${abi_floor}" -gt "${expected}" ]; then
    fail "policy floor for ${abi} (${abi_floor}) is ahead of this build (${expected})"
  fi
done

for abi in arm64-v8a armeabi-v7a; do
  url="${base_url}/${tag}/JXU-CampusHub-${tag}-${abi}.apk"
  code="$(curl -sS -o /dev/null -w '%{http_code}' --proto '=https' --tlsv1.2 \
    --retry 3 --retry-delay 2 --connect-timeout 20 --max-time 60 -I "${url}" || true)"
  [ "${code}" = "200" ] || fail "${url} is not downloadable yet (HTTP ${code})"
  echo "APK reachable: ${url}"
done

local_sha="$(sha256sum "${policy_file}" | cut -d' ' -f1)"
echo "Policy ${tag}: floor=${policy_floor} sha256=${local_sha}"

if [ "${dry_run}" = "true" ]; then
  echo "::notice::Dry run: validated ${tag} policy but did not upload it."
  exit 0
fi

endpoint="https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com"
if ! aws s3 cp "${policy_file}" "s3://${R2_BUCKET}/update-policy.json" \
  --endpoint-url "${endpoint}" \
  --content-type "application/json" \
  --cache-control "public, max-age=60" \
  --only-show-errors; then
  fail "upload of update-policy.json failed"
fi

remote_size="$(aws s3api head-object --bucket "${R2_BUCKET}" --key "update-policy.json" \
  --endpoint-url "${endpoint}" --query 'ContentLength' --output text)" \
  || fail "head-object of update-policy.json failed"
local_size="$(stat -c '%s' "${policy_file}")"
[ "${remote_size}" = "${local_size}" ] || fail "stored policy size ${remote_size} != local ${local_size}"

public_file="${work_dir}/public-update-policy.json"
cache_buster="$(date +%s)"
if ! curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --retry-delay 2 \
  --connect-timeout 20 --max-time 60 -o "${public_file}" \
  "${base_url}/update-policy.json?cb=${cache_buster}"; then
  fail "public download of ${base_url}/update-policy.json failed"
fi
public_sha="$(sha256sum "${public_file}" | cut -d' ' -f1)"
[ "${public_sha}" = "${local_sha}" ] || fail "public policy sha256 ${public_sha} != ${local_sha}"

echo "::notice::update-policy.json for ${tag} is live at ${base_url}/update-policy.json (${local_size} bytes)"
