#!/usr/bin/env bash
# preview.sh NEW [OLD]
#
# Shows what switching to the home-manager generation NEW (a store path from
# `nix build`) would change, compared with OLD (default: the live one). Only
# reads: it never runs anything from either generation.
#
# Store hashes are masked, or every rebuild would show up as a change. What
# that hides is listed under "Rebuilt": store paths whose name stayed the
# same but whose hash didn't. "Packages" lists the ones that are new, gone or
# another version.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
	echo "usage: preview.sh NEW [OLD]" >&2
	exit 2
fi
new=$(readlink -f "$1")
live=$(readlink -f "$HOME/.local/state/home-manager/gcroots/current-home")
old=$(readlink -f "${2:-$live}")
for gen in "$old" "$new"; do
	if [[ ! -f $gen/activate || ! -d $gen/home-files ]]; then
		echo "not a home-manager generation: $gen" >&2
		exit 2
	fi
done

echo "old: $old"
echo "new: $new"
if [[ $old == "$new" ]]; then
	echo "Same generation: nothing would change."
	exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

store_path='/nix/store/[a-z0-9]{32}-[A-Za-z0-9+._?=-]+'
mask() { sed -E 's#/nix/store/[a-z0-9]{32}-#/nix/store/#g'; }
# diff exits 1 for "different" and more than 1 for real trouble.
compare() { diff "$@" || [[ $? -eq 1 ]]; }
section() { printf '\n== %s\n' "$1"; }

# Settings merged into a writable file at activation (mutableSettings). The
# activation script names each file and the declared settings for it.
merged() {
	awk '
		/^ *display_path=/ { sub(/^ *display_path=/, ""); target = $0 }
		# The last store path on the line; the first is the program reading it.
		/^ *static=/ && match($0, /\/nix\/store\/[^ ]*\)"$/) {
			print target "\t" substr($0, RSTART, RLENGTH - 2)
		}
	' "$1/activate"
}

# Print the packages a generation installs, by name and version: what the
# links in its profile point to, so fonts and completions count too.
packages() {
	find "$1/home-path/" -type l -printf '%l\n' | { grep -oE "$store_path" || true; } | sort -u
}

# A copy of what a generation puts in place, with store links followed. Links
# out of the store (~/.config/nvim points at this checkout) lead to the same
# live files in both generations, so only their target is noted.
copy_files() {
	local link target
	cp -r --no-preserve=mode "$1/home-files/." "$2"
	while IFS= read -r -d '' link; do
		target=$(readlink -f "$1/home-files/$link" || true)
		rm "$2/$link"
		if [[ $target == /nix/store/* ]]; then
			cp -rL --no-preserve=mode "$target" "$2/$link"
		else
			echo "link out of the store: $target" >"$2/$link"
		fi
	done < <(find "$1/home-files/" -type l -printf '%P\0')
}

for side in old new; do
	mkdir -p "$tmp/$side/files"
	copy_files "${!side}" "$tmp/$side/files"
	cp --no-preserve=mode "${!side}/activate" "$tmp/$side/activate"
	(cd "${!side}/home-path/bin" && find . -mindepth 1 | sort) >"$tmp/$side/commands"
	merged "${!side}" >"$tmp/$side.merged"
	if [[ $(grep -c 'Merging Nix-generated config' "${!side}/activate") -ne $(wc -l <"$tmp/$side.merged") ]]; then
		echo "can't find all merged settings in ${!side}: home-manager's activation script changed" >&2
		exit 1
	fi
	packages "${!side}" >"$tmp/$side.packages"
	# Store paths named in those files, in the settings to merge (hooks, the
	# status line), and of the installed packages.
	{
		grep -rahoE "$store_path" "$tmp/$side" || true
		cut -f2 "$tmp/$side.merged" | xargs -r grep -ahoE "$store_path" || true
		cat "$tmp/$side.packages"
	} | sort -u >"$tmp/$side.paths"
	find "$tmp/$side" -type f -print0 |
		xargs -0 sed -i -E 's#/nix/store/[a-z0-9]{32}-#/nix/store/#g'
done

section "Files in the home directory"
(cd "$tmp" && compare -ru old/files new/files)

section "Files in the way"
# Home-manager refuses to replace a file it didn't put there, unless its
# contents are the same or the module sets `force`.
while IFS= read -r -d '' file; do
	path=$HOME/$file
	[[ -e $path || -L $path ]] || continue
	[[ $(readlink "$path") != /nix/store/*-home-manager-files/* ]] || continue
	cmp -s "$path" "$new/home-files/$file" || echo "$path exists and isn't home-manager's"
done < <(find "$new/home-files/" \( -type l -o -type f \) -printf '%P\0')

section "Activation script"
(cd "$tmp" && compare -u old/activate new/activate)

section "Commands on PATH"
compare "$tmp/old/commands" "$tmp/new/commands"

section "Packages"
compare <(mask <"$tmp/old.packages" | sort -u) <(mask <"$tmp/new.packages" | sort -u)

section "Rebuilt: same name, different contents or dependencies"
comm -13 "$tmp/old.paths" "$tmp/new.paths" | mask | sort -u >"$tmp/added"
comm -23 "$tmp/old.paths" "$tmp/new.paths" | mask | sort -u >"$tmp/removed"
comm -12 "$tmp/added" "$tmp/removed"

echo '{}' >"$tmp/nothing"
declared_in() { awk -F'\t' -v t="$2" '$1 == t { print $2 }' "$tmp/$1.merged"; }
while IFS= read -r target; do
	section "Merge into $target"
	before=$(declared_in old "$target")
	declared=$(declared_in new "$target")
	[[ -n $declared ]] || echo "No longer managed: the file stays as it is."
	if [[ -c $target || (-e $target && ! -r $target) ||
		(! -s $target && -n ${CLAUDECODE-} && $target == "$HOME/.gemini/"*) ||
		# Set by the agy wrapper (programs/antigravity.nix).
		(! -s $target && -n ${AGY_CLI_DISABLE_AUTO_UPDATE-} && $target == "$HOME/.claude/"*) ]]; then
		echo "Cannot read $target from inside this sandbox. Run from a terminal:"
		echo "  bash .agents/skills/verify/preview.sh $new"
		continue
	fi
	if [[ ! -s $target ]]; then
		echo "No live file: it would be created with the declared settings, if any."
		continue
	fi
	if ! jq -e . "$target" "${before:-$tmp/nothing}" "${declared:-$tmp/nothing}" >/dev/null 2>&1; then
		echo "Not plain JSON (comments?), so no preview: compare it with ${declared:-$before}"
		continue
	fi
	# The same merge as home-manager's: declared keys win, lists are replaced.
	compare -u --label live --label "after switch" \
		<(jq -S . "$target" | mask) \
		<(jq -S --slurpfile d "${declared:-$tmp/nothing}" '. * $d[0]' "$target" | mask)
	# A key that is no longer declared isn't removed from the live file.
	jq -nr --slurpfile b "${before:-$tmp/nothing}" --slurpfile a "${declared:-$tmp/nothing}" \
		--slurpfile l "$target" '
		def keys_of: [paths | select(all(.[]; type == "string"))];
		(($b[0] | keys_of) - ($a[0] | keys_of))[] as $p
		| select($l[0] | (try getpath($p) catch null) != null)
		| "no longer declared, but stays set: \($p | join("."))"
	'
done < <(cut -f1 "$tmp/old.merged" "$tmp/new.merged" | sort -u)
