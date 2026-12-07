#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# draft-release.sh - turns the release files of a build into a draft release on GitHub and, with PUBLISH=yes,
# publishes that draft as the latest release. Run by the job "release" of .github/workflows/build.yml, the
# only job that creates, publishes or deletes releases.
#
# Usage: draft-release.sh DIR
#   DIR holds what make-release.sh wrote: SHA256SUMS.txt, release-notes.md and the release assets.
#
# Environment:
#   TAG                  release tag, mbdyn-<first 8 of the MBDyn commit>-<yyyymmdd, UTC>
#   KIND                 release | prerelease
#   NIGHTLY              yes for a nightly run (scheduled, or started by hand with "nightly"), else no
#   PUBLISH              yes: publish the complete draft as the latest release (not a prerelease); the
#                        workflow sets it for a nightly run whose exe passed the workbench tests. Default no
#   GITHUB_REPOSITORY    owner/name
#   GITHUB_SHA           commit of this repository the new tag points at
#   GH_TOKEN             token with contents: write (GitHub lists draft releases only to such a token)
#   GITHUB_STEP_SUMMARY  optional: the draft's URL and checksums are appended to it
#
# Rules (docs/DECISIONS.md, Releases):
#   - a published release with the same tag is never touched: exit 1;
#   - a nightly run replaces only a nightly draft of its tag (title "..., nightly develop)"). When a draft
#     started by hand has the tag (perhaps being tested), the nightly run leaves it and exits 0: that
#     commit is built already;
#   - a run started by hand replaces any draft of its tag;
#   - the draft is created as "<title> (incomplete)" and gets its title only when every file arrived; a
#     draft that lacks files is deleted and the script exits 1, so that the next nightly run builds again;
#   - with PUBLISH=yes the complete draft is published and marked latest; a failure there exits 1 and
#     leaves the draft (immutable releases: nothing is published half);
#   - afterwards a nightly run deletes the other nightly drafts: one unpublished nightly build is enough.
# The workflow runs this script for one run at a time (job-level concurrency group), so the release list
# cannot change between reading it and acting on it.

set -euo pipefail

dir=${1:?usage: draft-release.sh DIR}
: "${TAG:?}" "${KIND:?}" "${NIGHTLY:?}" "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}"
repo=(--repo "$GITHUB_REPOSITORY")
mark=", nightly develop)"

# Every release, drafts included: tag <TAB> true|false (draft) <TAB> title. GitHub's "release by tag" does
# not return drafts, so look in the list.
releases() {
    gh release list "${repo[@]}" --limit 1000 --json tagName,isDraft,name \
        --jq '.[] | [.tagName, (.isDraft | tostring), .name] | @tsv'
}

cd "$dir"
sha256sum -c SHA256SUMS.txt                                   # the files are those make-release.sh checked
mapfile -t files < <(find . -maxdepth 1 -type f ! -name release-notes.md -printf '%f\n' | LC_ALL=C sort)

# --- an earlier release with this tag (same MBDyn commit, same UTC day) --------------------------------
same=$(releases | awk -F '\t' -v t="$TAG" '$1 == t')
n=0
while IFS=$'\t' read -r _ draft name; do
    [ -n "$draft" ] || continue
    n=$((n + 1))
    if [ "$draft" != true ]; then
        echo "release $TAG is published already; not touching it" >&2
        exit 1
    fi
    if [ "$NIGHTLY" = yes ] && [[ $name != *"$mark"* ]]; then
        echo "::notice::a draft of $TAG started by hand exists ($name); the nightly run leaves it"
        exit 0
    fi
done <<< "$same"
for ((i = 0; i < n; i++)); do
    echo "a draft $TAG exists: replacing it"
    gh release delete "$TAG" "${repo[@]}" --yes
done

# --- the new draft ------------------------------------------------------------------------------------
flags=(--draft)
[ "$KIND" = prerelease ] && flags+=(--prerelease)
short=${TAG#mbdyn-}
when=${short#*-}
[ "$NIGHTLY" = yes ] && when="$when, nightly develop"
title="MBDyn ${short%-*} for Windows x64 ($when)"

# The release creates tag TAG at GITHUB_SHA. When .github/workflows on the default branch changed during
# the run, GitHub wants the "workflows" permission for that tag, which GITHUB_TOKEN never has: HTTP 403
# "Resource not accessible by integration" (docs/DECISIONS.md, Releases).
url=$(gh release create "$TAG" "${repo[@]}" "${flags[@]}" --target "$GITHUB_SHA" \
          --title "$title (incomplete)" --notes-file release-notes.md "${files[@]}" | tail -n 1) || {
    echo "::error::creating the draft release failed. If the workflow files on the default branch changed" \
         "while this run was going (HTTP 403), start the build again from the current branch."
    exit 1
}
want=$(printf '%s\n' "${files[@]}")
got=$(gh release view "$TAG" "${repo[@]}" --json assets \
          --jq '.assets[] | select(.state == "uploaded") | .name' | LC_ALL=C sort)
if [ "$want" != "$got" ]; then
    echo "::error::the draft release lacks files; removing it so that the next run builds again"
    diff <(echo "$want") <(echo "$got") || true
    gh release delete "$TAG" "${repo[@]}" --yes
    exit 1
fi
gh release edit "$TAG" "${repo[@]}" --title "$title" > /dev/null
echo "draft release: $url"

# --- publish (nightly build that passed the workbench tests) ------------------------------------------
published=no
if [ "${PUBLISH:-no}" = yes ]; then
    # Publishing creates the tag, so the HTTP 403 of a changed workflow (above) can happen here too.
    gh release edit "$TAG" "${repo[@]}" --draft=false --prerelease=false --latest > /dev/null || {
        echo "::error::publishing $TAG failed; the complete draft stays. Publish it by hand, or start the"              "build again from the current branch (HTTP 403 after a workflow change)."
        exit 1
    }
    published=yes
    echo "published $TAG as the latest release"
fi

# --- older nightly drafts (also "(incomplete)" ones); drafts of builds started by hand stay --------------
if [ "$NIGHTLY" = yes ]; then
    releases | awk -F '\t' -v t="$TAG" -v m="$mark" '$2 == "true" && $1 != t && index($3, m)' | cut -f 1 |
    while read -r old; do
        echo "removing the older nightly draft $old"
        gh release delete "$old" "${repo[@]}" --yes
    done
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        if [ "$published" = yes ]; then echo "### Published as the latest release: $TAG"
        else echo "### Draft release ($KIND): $url"; fi
        echo '```'; cat SHA256SUMS.txt; echo '```'
    } >> "$GITHUB_STEP_SUMMARY"
fi
