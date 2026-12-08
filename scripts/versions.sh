#!/bin/sh
# Reports whether the versions written down in the manifests are still current upstream.
#
#   ./scripts/versions.sh              # the extension row uses this machine's GNOME Shell
#   ./scripts/versions.sh --shell 49   # judge it against a different shell version instead
#
# It fetches from each upstream and prints a table; it changes nothing. Bumping a pin is a
# manual edit, and docs/version-pins.md has the steps for each of the three.
#
# Exit status: 0 when every pin is current, 1 when one is behind or a coupled pin only
# half-matches, 2 when a row could not be judged at all. A check that could not run must
# not look like a check that passed, so an unreachable upstream is never reported as
# current.
set -eu

cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"

# The extension's version is chosen by the GNOME Shell the fleet runs, not by the newest
# release extensions.gnome.org has, so the shell version has to come from somewhere. An
# explicit one wins over guessing from the machine running this.
shell=${SHELL_VERSION:-}
while [ $# -gt 0 ]; do
	case "$1" in
	--shell)
		if [ $# -lt 2 ]; then
			printf 'usage: %s [--shell <gnome-shell version>]\n' "$0" >&2
			exit 2
		fi
		shell=$2
		shift 2
		;;
	*)
		printf 'usage: %s [--shell <gnome-shell version>]\n' "$0" >&2
		exit 2
		;;
	esac
done

if ! command -v curl >/dev/null 2>&1; then
	printf 'versions: curl not found\n' >&2
	exit 2
fi

behind=0
unknown=0
notes=

row() { printf '%-13s %-14s %-14s %s\n' "$1" "$2" "$3" "$4"; }
note() { notes="$notes
  $1"; }

printf '%-13s %-14s %-14s %s\n' pin pinned upstream verdict

# GitHub answers /releases/latest with a redirect to the newest release, so the tag is the
# last segment of its Location. A HEAD request downloads no asset, and no API token is
# needed, so this is not subject to the API's rate limit.
github_latest() {
	curl -fsSI -o /dev/null -w '%{redirect_url}\n' "$1/releases/latest" |
		sed -n 's|.*tag/\(.*\)$|\1|p'
}

# --- comtrya: the version the fleet installs, held once in the manifest that installs it.
pinned=$(sed -n 's/.*{% set comtrya_version = "\([^"]*\)" %}.*/\1/p' \
	manifests/base/comtrya.yaml)
if [ -z "$pinned" ]; then
	row comtrya '-' '-' 'no comtrya_version in the manifest'
	unknown=1
else
	latest=$(github_latest https://github.com/comtrya/comtrya) || latest=
	if [ -z "$latest" ]; then
		row comtrya "$pinned" '-' 'unreachable'
		unknown=1
	elif [ "$pinned" = "$latest" ]; then
		row comtrya "$pinned" "$latest" current
	else
		row comtrya "$pinned" "$latest" 'behind'
		behind=1
		note 'comtrya: manifests/base/comtrya.yaml, then docs/version-pins.md#comtrya'
	fi
fi

# --- Tiling Shell: extensions.gnome.org serves a different build per GNOME Shell version,
# and the newest one is not necessarily the one that loads here. Five places in one manifest
# carry the pin — the version_tag in the URL, the cached zip's name twice over, its sha256,
# and the version the extract guard tests — so the name and the guard are read back and
# compared with each other before either of them is trusted.
uuid=tilingshell@ferrarodomenico.com
tag=$(sed -n 's/.*version_tag=\([0-9]*\).*/\1/p' manifests/base/desktop.yaml)
pinned=$(sed -n 's|.*/tilingshell-\([0-9]*\)\.zip.*|\1|p;
	s|.*"version": \([0-9]*\).*|\1|p' manifests/base/desktop.yaml | sort -u)
if [ -z "$tag" ] || [ -z "$pinned" ]; then
	row tilingshell '-' '-' 'cannot read the pin from desktop.yaml'
	unknown=1
elif [ "$(printf '%s\n' "$pinned" | wc -l)" -gt 1 ]; then
	row tilingshell "$(printf '%s' "$pinned" | paste -sd, -)" '-' 'half-bumped'
	behind=1
	note 'tilingshell: the cached name and the guard disagree; docs/version-pins.md#tiling-shell'
else
	if [ -z "$shell" ] && command -v gnome-shell >/dev/null 2>&1; then
		shell=$(gnome-shell --version | sed -n 's/^[^0-9]*\([0-9][0-9]*\).*/\1/p')
	fi
	if [ -z "$shell" ]; then
		row tilingshell "$pinned (pk $tag)" '-' 'no GNOME Shell version; pass --shell N'
		unknown=1
	else
		json=$(curl -fsS \
			"https://extensions.gnome.org/extension-info/?uuid=$uuid&shell_version=$shell") ||
			json=
		served=$(printf '%s' "$json" | tr -d ' \n' |
			sed -n 's/.*"'"$shell"'":{"pk":\([0-9]*\),"version":\([0-9]*\)}.*/\1 \2/p')
		if [ -z "$served" ] && [ -n "$json" ]; then
			row tilingshell "$pinned (pk $tag)" '-' "no build for GNOME Shell $shell"
			behind=1
			note 'tilingshell: extensions.gnome.org has nothing for this shell; check the map by hand'
		elif [ -z "$served" ]; then
			row tilingshell "$pinned (pk $tag)" '-' 'unreachable'
			unknown=1
		else
			up_pk=${served%% *}
			up_version=${served##* }
			if [ "$pinned" = "$up_version" ] && [ "$tag" = "$up_pk" ]; then
				row tilingshell "$pinned (pk $tag)" "$up_version (pk $up_pk)" \
					"current for GNOME Shell $shell"
			else
				row tilingshell "$pinned (pk $tag)" "$up_version (pk $up_pk)" \
					"behind for GNOME Shell $shell"
				behind=1
				note 'tilingshell: manifests/base/desktop.yaml, five places together; docs/version-pins.md#tiling-shell'
			fi
		fi
	fi
fi

# --- Selawik: upstream's only release, from 2015. Worth a row because a checksum failure
# here is an integrity incident rather than an upgrade, and this says which it is.
pinned=$(sed -n 's|.*releases/download/\([^/]*\)/.*|\1|p' manifests/base/fonts.yaml)
if [ -z "$pinned" ]; then
	row selawik '-' '-' 'cannot read the pin from fonts.yaml'
	unknown=1
else
	latest=$(github_latest https://github.com/microsoft/Selawik) || latest=
	if [ -z "$latest" ]; then
		row selawik "$pinned" '-' 'unreachable'
		unknown=1
	elif [ "$pinned" = "$latest" ]; then
		row selawik "$pinned" "$latest" current
	else
		row selawik "$pinned" "$latest" 'behind'
		behind=1
		note 'selawik: manifests/base/fonts.yaml, URL and sha256 together; docs/version-pins.md#selawik'
	fi
fi

if [ -n "$notes" ]; then
	printf '%s\n' "$notes" | tail -n +2
fi

# The floating sources are the majority of what these manifests install, and the corefonts
# archives are the one kind of checksum failure that is not an upgrade, so say which is
# which rather than leaving a three-row table to imply it is the whole list.
printf '\nNot checked, by design: Fedora packages and groups, the two COPRs, the Chrome and\n'
printf 'Brave repositories, Flatpaks, and the RPM Fusion release (derived at runtime). The\n'
printf 'eight corefonts archives have no version to track and are pinned by sha256 alone.\n'
printf 'See docs/version-pins.md.\n'

if [ "$unknown" -ne 0 ]; then
	exit 2
fi
if [ "$behind" -ne 0 ]; then
	exit 1
fi
