#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 4 ]]; then
  echo "Usage: bash scripts/scan-image.sh TARGET PLATFORM NEW_OUTPUT_DIRECTORY /absolute/path/to/trivy" >&2
  exit 2
fi
target=$1
platform=$2
output=$3
scanner=$4
case "$target" in grind-build|build|final|umbrel-web) ;; *) exit 2 ;; esac
case "$platform" in linux/amd64|linux/arm64) ;; *) exit 2 ;; esac
[[ "$scanner" == /* ]] || exit 2

root=$(git rev-parse --show-toplevel)
cd "$root"
commit=$(git rev-parse HEAD)
mkdir "$output"
output=$(cd "$output" && pwd)
scratch=$(mktemp -d)
started=$(date -u +%FT%TZ)
recipe_hashes='{}'
image=''
image_id=''
manifest_digest=''
scanner_version='null'
phase=recipe-hashes
tag=''

finish() {
  local exit_code=$? status=complete
  if [[ $exit_code != 0 ]]; then
    status=unavailable
    echo "$target ($platform): evidence unavailable during $phase" >&2
  fi
  local empty_object='{}'
  jq -n --arg target "$target" --arg platform "$platform" --arg commit "$commit" \
    --argjson recipeHashes "${recipe_hashes:-$empty_object}" --arg image "$image" --arg imageId "$image_id" \
    --arg manifestDigest "$manifest_digest" --argjson scanner "${scanner_version:-null}" \
    --arg startedAt "$started" --arg finishedAt "$(date -u +%FT%TZ)" \
    --arg status "$status" --arg phase "$phase" --argjson exitCode "$exit_code" '
      {schemaVersion: 1, $target, $platform, $commit, $recipeHashes,
       image: {reference: $image, configDigest: $imageId, manifestOrIndexDigest: $manifestDigest}
         | map_values(select(length > 0)),
       $scanner, $startedAt, $finishedAt, $status, $phase, $exitCode}
    ' > "$output/provenance.json"
  if [[ -n "$tag" ]]; then
    docker image rm "$tag" >/dev/null 2>&1 || true
  fi
  rm -rf "$scratch"
}
trap finish EXIT

recipe_hashes=$(shasum -a 256 Dockerfile umbrel/docker-compose.yml package.json package-lock.json |
  jq -Rn '[inputs | split("  ") | {key: .[1], value: .[0]}] | from_entries')

phase='scanner-install'
[[ -f "$scanner" && -x "$scanner" ]] || exit 1
phase='scanner-version'
scanner_version=$("$scanner" --config /dev/null --cache-dir "$scratch/cache" version --format json |
  jq -ce 'select(.Version | type == "string" and length > 0)')

if [[ "$target" == umbrel-web ]]; then
  phase=compose-resolution
  image=$(docker compose -f umbrel/docker-compose.yml config --no-interpolate --format json |
    jq -er '.services.web.image | select(type == "string" and length > 0)')
  phase=registry-pull
  docker pull --platform "$platform" -- "$image" | tee "$scratch/pull.log"
  phase='image-identity'
  manifest_digest=$(jq -Rser '[split("\n")[] | capture("^Digest: (?<digest>sha256:[0-9a-f]{64})$").digest]
    | select(length == 1) | .[0]' "$scratch/pull.log")
  inspection=$(docker image inspect -- "$image")
  jq -e --arg digest "$manifest_digest"     'any(.[0].RepoDigests[]?; endswith("@" + $digest))' <<< "$inspection" >/dev/null
else
  phase=build
  image="Dockerfile:$target"
  tag="satoshisearch-evidence:$target-$$"
  build_args=(--pull --load --platform "$platform")
  if [[ "$target" != final ]]; then
    build_args+=(--target "$target")
  fi
  docker buildx build "${build_args[@]}" \
    --metadata-file "$scratch/build.json" --tag "$tag" .
  phase='image-identity'
  inspection=$(docker image inspect "$tag")
fi
image_id=$(jq -er --arg platform "$platform" '
  .[0] | select((.Os + "/" + .Architecture) == $platform)
  | .Id | select(test("^sha256:[0-9a-f]{64}$"))
' <<< "$inspection")
if [[ "$target" != umbrel-web ]]; then
  jq -e --arg id "$image_id" '."containerimage.config.digest" == $id' "$scratch/build.json" >/dev/null
  # The classic Docker exporter reports the config digest as containerimage.digest.
  manifest_digest=$(jq -r --arg id "$image_id" '
    ."containerimage.digest" | if type == "string" and . != $id and
      test("^sha256:[0-9a-f]{64}$") then . else "" end
  ' "$scratch/build.json")
fi

# Run away from the checkout, with no repository Trivy config or ignore file.
cd "$scratch"
trivy=("$scanner" --config /dev/null --cache-dir "$scratch/cache")
phase=database
"${trivy[@]}" image --download-db-only --timeout 8m
scanner_version=$("${trivy[@]}" version --format json |
  jq -ce 'select(.VulnerabilityDB.UpdatedAt and .VulnerabilityDB.DownloadedAt)')
phase=scan
"${trivy[@]}" image --image-src docker --platform "$platform" --timeout 8m --skip-db-update \
  --scanners vuln --pkg-types os,library --severity UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL \
  --ignorefile /dev/null --list-all-pkgs --format json --output findings.json "$image_id"
jq -e --arg id "$image_id" '
  .ArtifactType == "container_image" and .Metadata.ImageID == $id
  and any(.Results[]; (.Packages // []) | length > 0)
' findings.json >/dev/null
scanner_version=$("${trivy[@]}" version --format json |
  jq -ce 'select(.VulnerabilityDB.UpdatedAt and .VulnerabilityDB.DownloadedAt)')
phase=sbom
"${trivy[@]}" convert --format cyclonedx --output sbom.cdx.json findings.json
jq -e '.bomFormat == "CycloneDX" and (.components | length > 0)' sbom.cdx.json >/dev/null

phase=publish
mv findings.json sbom.cdx.json "$output/"
phase=complete
