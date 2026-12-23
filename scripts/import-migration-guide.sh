#!/usr/bin/env bash
# Import the upstream migration guides of a component into its dev and
# latest documentation versions. Updatecli runs this script, see
# updatecli/updatecli.d/import-migration-guide.yaml.
#
# The script only creates pages. It never changes an existing page, because
# maintainers edit an imported page after the import.
#
# Updatecli reads stdout to decide if the target changed. Print to stdout only
# when a page is created, or would be created in a dry run. Print all other
# messages to stderr.

set -euo pipefail

usage() {
  cat >&2 <<EOF
Usage: $(basename "$0")
  <kw_component> # must be one of admission-controller sbom-scanner runtime-enforcer network-enforcer
  <migration_guides_dir> # directory with the upstream vA.B.C-to-vD.E.F.md files
EOF
}

if [[ "$#" -ne 2 ]]; then
  usage
  exit 1
fi

kw_component="$1"
guides_dir="$(realpath "$2")"

case "$kw_component" in
  admission-controller) name_key="admc" ;;
  sbom-scanner) name_key="sboms" ;;
  runtime-enforcer) name_key="rte" ;;
  network-enforcer) name_key="ne" ;;
  *)
    echo "Error: invalid component '$kw_component'." >&2
    usage
    exit 1
    ;;
esac

command -v pandoc >/dev/null || {
  echo "Error: pandoc not found." >&2
  exit 1
}

cd "$(dirname "$0")/.."

# Import a guide into the dev version, or into the latest version. The
# upstream release commit adds the guide for vX.Y.0, and the docs promotion
# can run before this import. Then vX.Y is the latest version, not the dev
# version. The guides for the patch releases of vX.Y also go to the latest
# version.
version_dirs=()
for marker in "^prerelease:" "^display:.*-latest"; do
  found=()
  for dir in docs/"$kw_component"/version-*; do
    if grep -qs "$marker" "$dir/antora.yml"; then
      found+=("$dir")
    fi
  done

  if [[ "${#found[@]}" -ne 1 ]]; then
    echo "Error: docs/$kw_component: expected exactly 1 version directory with '$marker' in antora.yml, found ${#found[@]}." >&2
    exit 1
  fi

  version_dirs+=("${found[0]}")
done

shopt -s nullglob
for version_dir in "${version_dirs[@]}"; do
  version="${version_dir##*/version-}"
  migration_dir="$version_dir/modules/en/pages/community-specific/howtos/migration"
  nav_file="$version_dir/modules/en/partials/community-specific/nav-migrations.adoc"

  for guide in "$guides_dir"/v*-to-v"$version".*.md; do
    guide_name="$(basename "$guide" .md)"
    page="$migration_dir/$guide_name.adoc"

    if [[ -e "$page" ]]; then
      echo "Skipping '$guide': '$page' exists." >&2
      continue
    fi

    if [[ "${DRY_RUN:-false}" == "true" ]]; then
      echo "Would create '$page' from '$guide'"
      continue
    fi

    # The title of a guide for a minor release has the minor versions only,
    # for example "v1.39 to v1.40".
    from_label="${guide_name%%-to-*}"
    to_label="${guide_name##*-to-}"
    if [[ "$to_label" == *.0 ]]; then
      from_label="${from_label%.*}"
      to_label="${to_label%.*}"
    fi

    # The first line of an upstream guide is always its title. The page title
    # replaces it.
    body="$(tail -n +2 "$guide" |
      pandoc --from gfm --to asciidoc --wrap=preserve --shift-heading-level-by=-1 |
      sed -E 's/^\[\[([^]]+)\]\]$/[#\1]/')"

    cat >"$page" <<EOF
include::partial\$variables.adoc[]

= $from_label to $to_label
:page-languages: [en, de, es, fr, ja, pt, zh]
:revdate: $(date +%F)
:page-revdate: {revdate}
:description: Migrate {$name_key-name} from $from_label to $to_label. Review the breaking changes and other important changes of $to_label.
:doc-persona: ["kubewarden-operator"]
:doc-topic: ["migration", "upgrade"]
:doc-type: ["howto"]
:keywords: ["{$name_key-name}", "kubewarden", "migration", "upgrade"]
:sidebar_label: From $from_label to $to_label
:current-version: {page-origin-branch}

This guide shows the breaking changes and other important changes in
{$name_key-name} $to_label, and how to migrate from $from_label.

$body
EOF

    sed -i "/^\/\/ tag::nav\[\]$/a *** xref:community-specific/howtos/migration/$guide_name.adoc[]" "$nav_file"

    echo "Created '$page' from '$guide'"
  done
done
