#!/usr/bin/env bash
# Install the pinned actionlint for later steps of the GitHub Actions job.
set -euo pipefail

: "${RUNNER_TEMP:?}" "${GITHUB_PATH:?}"
version=1.7.12
case "$(uname -m)" in
  x86_64 | amd64)
    arch=amd64
    sha=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8
    ;;
  aarch64 | arm64)
    arch=arm64
    sha=325e971b6ba9bfa504672e29be93c24981eeb1c07576d730e9f7c8805afff0c6
    ;;
  *)
    echo "::error::No actionlint checksum for $(uname -m)"
    exit 1
    ;;
esac

dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
archive="actionlint_${version}_linux_${arch}.tar.gz"
curl -fsSL --retry 3 -o "$dir/$archive" "https://github.com/rhysd/actionlint/releases/download/v${version}/${archive}"
echo "$sha  $dir/$archive" | sha256sum --check --quiet
install_dir="$RUNNER_TEMP/actionlint-bin"
mkdir -p "$install_dir"
tar -xzf "$dir/$archive" -C "$install_dir" actionlint
echo "$install_dir" >> "$GITHUB_PATH"
