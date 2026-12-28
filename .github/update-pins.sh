#!/usr/bin/env bash
# Rewrites every pin in the workflows and deploy/Containerfile from the
# version written beside it, and reads nothing else:
#
#   actions       the newest release within the major in the comment
#   base images   the digest the tag has now
#   downloads     the SHA-256 of the release named by <TOOL>_VERSION
#
# So a version is changed by hand and this follows it (DEVELOPMENT.md,
# "Updating the pinned tools"). Needs git, curl and sha256sum.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

replace() {
    local file="$1" old="$2" new="$3" text
    if [ "$old" = "$new" ] || ! grep -qF "$old" "$file"; then return; fi
    text="$(cat "$file"; printf x)"
    text="${text//"$old"/"$new"}"
    printf '%s' "${text%x}" > "$file"
    echo "$file: $old -> $new"
}

echo "== actions"
grep -rhoE 'uses: [^ ]+@[0-9a-f]{40} # v[0-9.]+' .github/workflows | sort -u \
    | while read -r _ pinned _ version; do
        repository="${pinned%@*}"
        major="${version%%.*}"
        # An annotated tag lists its own hash first and the commit's as ^{}.
        newest="$(git ls-remote --tags --sort=version:refname "https://github.com/$repository" "refs/tags/$major.*" | tail -n 1)"
        commit="${newest%%[[:space:]]*}"
        tag="${newest##*refs/tags/}"
        tag="${tag%^\{\}}"
        [ -n "$commit" ] || { echo "no $major release of $repository" >&2; exit 1; }
        for file in .github/workflows/*.yml; do
            replace "$file" "$pinned # $version" "$repository@$commit # $tag"
        done
    done

echo "== base images"
grep -oE '^FROM docker\.io/library/[^ ]+' deploy/Containerfile \
    | while read -r _ pinned; do
        image="${pinned#docker.io/library/}"
        image="${image%@*}"
        name="${image%:*}"
        token="$(curl -fsSL "https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/$name:pull" \
            | sed -E 's/.*"token":"([^"]+)".*/\1/')"
        digest="$(curl -fsSI -H "Authorization: Bearer $token" \
            -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
            "https://registry-1.docker.io/v2/library/$name/manifests/${image#*:}" \
            | tr -d '\r' | sed -nE 's/^docker-content-digest: //Ip')"
        [ -n "$digest" ] || { echo "no digest for $image" >&2; exit 1; }
        replace deploy/Containerfile "$pinned" "docker.io/library/$image@$digest"
    done

echo "== downloads"
version_of() { sed -nE "s/^ +$1_VERSION: v//p" .github/workflows/*.yml; }
refresh_sum() {
    local tool="$1" url="$2" file sum old
    file="$(grep -lE "^ +${tool}_SHA256: " .github/workflows/*.yml)"
    sum="$(curl -fsSL "$url" | sha256sum | cut -d' ' -f1)"
    old="$(sed -nE "s/^ +${tool}_SHA256: //p" "$file")"
    replace "$file" "${tool}_SHA256: $old" "${tool}_SHA256: $sum"
}
github=https://github.com
actionlint="$(version_of ACTIONLINT)"
d2="$(version_of D2)"
mdbook="$(version_of MDBOOK)"
refresh_sum ACTIONLINT "$github/rhysd/actionlint/releases/download/v$actionlint/actionlint_${actionlint}_linux_amd64.tar.gz"
refresh_sum D2 "$github/d2lang/d2/releases/download/v$d2/d2-v$d2-linux-amd64.tar.gz"
refresh_sum MDBOOK "$github/rust-lang/mdBook/releases/download/v$mdbook/mdbook-v$mdbook-x86_64-unknown-linux-gnu.tar.gz"
