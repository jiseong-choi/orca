#!/usr/bin/env bash
set -euo pipefail

mac_asset=Orca-Custom-arm64.zip
windows_asset=Orca-Custom-windows-x64.exe
windows_label='Orca Custom Windows x64 (idle-safe v1)'

fail() { printf '%s\n' "$*" >&2; exit 1; }

release_json() {
  local stderr release
  stderr=$(mktemp)
  if release=$(gh api "repos/$GH_REPO/releases/tags/$1" 2>"$stderr"); then
    printf '%s\n' "$release"
  elif grep -Fq '(HTTP 404)' "$stderr"; then
    printf '{}\n'
  else
    cat "$stderr" >&2
    rm -f "$stderr"
    return 1
  fi
  rm -f "$stderr"
}

tag_revision() {
  gh api "repos/$GH_REPO/git/ref/tags/$1" --jq 'select(.object.type == "commit") | .object.sha'
}

has_release() { jq -e '.id != null' >/dev/null <<<"$1"; }
has_asset() {
  jq -e --arg name "$2" 'any(.assets[]?; .name == $name and .state == "uploaded" and .size > 0)' >/dev/null <<<"$1"
}

verify_release() {
  jq -e --arg tag "$2" --arg revision "$3" \
    '.tag_name == $tag and .target_commitish == $revision and .prerelease == false' >/dev/null <<<"$1" ||
    fail "Existing release $2 does not match $3"
  if jq -e '.draft == false' >/dev/null <<<"$1"; then
    [[ $(tag_revision "$2") == "$3" ]] || fail "Release tag $2 does not point to $3"
  fi
}

prepare() {
  local revision=$GITHUB_SHA version tag release
  local build_mac=true build_windows=true publish=true
  [[ $revision =~ ^[0-9a-f]{40}$ ]] || fail 'Expected a full release commit SHA'
  version=$(gh api "repos/$GH_REPO/contents/orca-custom/base.json?ref=$revision" --jq .content |
    base64 --decode | jq -er '.tag | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))')
  tag="custom-$version-${revision:0:12}"
  release=$(release_json "$tag")

  if has_release "$release"; then
    verify_release "$release" "$tag" "$revision"
    if has_asset "$release" "$mac_asset"; then build_mac=false; fi
    if has_asset "$release" "$windows_asset"; then build_windows=false; fi
    if [[ $build_mac == false && $build_windows == false ]] && jq -e '.draft == false' >/dev/null <<<"$release"; then
      publish=false
    fi
  fi

  {
    printf 'revision=%s\nversion=%s\ntag=%s\n' "$revision" "$version" "$tag"
    printf 'build_mac=%s\nbuild_windows=%s\npublish=%s\n' "$build_mac" "$build_windows" "$publish"
  } >> "$GITHUB_OUTPUT"
}

publish() {
  local tag=$RELEASE_TAG revision=$RELEASE_REVISION version=$RELEASE_VERSION
  local release asset notes
  local -a wanted=("$mac_asset" "$windows_asset") uploads=()
  [[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && $revision =~ ^[0-9a-f]{40}$ && $tag == "custom-$version-${revision:0:12}" ]] ||
    fail 'Invalid release identity'
  release=$(release_json "$tag")
  if has_release "$release"; then verify_release "$release" "$tag" "$revision"; fi

  for asset in "${wanted[@]}"; do
    if has_asset "$release" "$asset"; then continue; fi
    [[ -s "release-assets/$asset" ]] || fail "Missing build artifact: $asset"
    if [[ $asset == "$windows_asset" ]]; then
      uploads+=("release-assets/$asset#$windows_label")
    else
      uploads+=("release-assets/$asset")
    fi
  done

  if ! has_release "$release"; then
    printf -v notes 'Personal Orca Custom build based on stablyai/orca %s. Includes cross-host chat tabs and workspace split views.\n\nmacOS arm64 is ad-hoc signed. Windows x64 is unsigned.\n\nSource %s.' "$version" "$revision"
    gh release create "$tag" "${uploads[@]}" --target "$revision" --latest --title "Orca Custom $version · macOS and Windows" --notes "$notes"
  else
    if ((${#uploads[@]})); then gh release upload "$tag" "${uploads[@]}"; fi
    if jq -e '.draft == true' >/dev/null <<<"$release"; then gh release edit "$tag" --draft=false --latest; fi
  fi
}

case ${1:-} in
  prepare) prepare ;;
  publish) publish ;;
  *) fail 'Usage: release.sh prepare|publish' ;;
esac
