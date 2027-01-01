# host-check
#
# Warns about this machine's state below home-manager, which neither
# `nix flake check` nor a switch looks at: the Nix daemon, the owner of the
# store, failed services, a pending reboot, disk encryption, the firewall,
# and the Neovim plugins, which Renovate doesn't update. It only reads and
# never needs root.
#
# Runs after every `hms`, so it always exits 0: a warning isn't a failed
# switch. Run it from a terminal; Claude Code's sandbox hides what it reads.
#
# Settings, from programs/host-check.nix:
#   HOST_CHECK_NIX_VERSION  oldest daemon version that is fine
#   HOST_CHECK_CHECKOUT     nix-config checkout, empty if there is none
#   HOST_CHECK_AGY_PROFILE  AppArmor profile agy needs, empty without agy
# For the tests:
#   HOST_CHECK_ROOT         prefix of every absolute path read
#   HOST_CHECK_STORE_OWNER  expected owner of store paths

root=${HOST_CHECK_ROOT-}
max_pin_days=45
warnings=0
ok() { echo "ok   $1"; }
warn() {
	echo "WARN $1: $2"
	warnings=$((warnings + 1))
}
skip() { echo "skip $1: $2"; }

# The running daemon, not the installed one: an upgrade that missed the
# system profile, or a missing restart, leaves the old daemon running.
check_daemon() {
	local want=${HOST_CHECK_NIX_VERSION-} info have
	want=${want%%[!0-9.]*} # nixpkgs calls a patched build 2.35.6+1
	if [[ $(nix --version 2>/dev/null) == *Determinate* ]]; then
		skip "Nix daemon" "Determinate Nix has its own versions; run 'determinate-nixd version'"
		return
	fi
	if ! info=$(nix --extra-experimental-features nix-command store info --json 2>/dev/null) ||
		! have=$(jq -er '.version' <<<"$info" 2>/dev/null); then
		warn "Nix daemon" "'nix store info' gave no version; is nix-daemon running?"
	elif [[ -z $want ]]; then
		skip "Nix daemon" "$have is running, but there is no version to compare it with"
	elif [[ $(printf '%s\n' "$want" "$have" | sort -V | head -n 1) != "$want" ]]; then
		warn "Nix daemon" "$have is running, nixpkgs has $want; see Upgrading Nix in nix-config's README"
	else
		ok "Nix daemon $have"
	fi
}

# CVE-2026-110452: older installers left the first store paths, the root
# daemon's binary among them, owned by the user. Build users own the outputs
# of a running build for a moment. Looks at every store path itself, and
# inside those of the installed Nix, which root runs; reading the whole
# store would take too long after each switch.
check_store_owner() {
	local owner=${HOST_CHECK_STORE_OWNER:-root} listing count closure
	if ! listing=$(find "$root/nix/store" -mindepth 1 -maxdepth 1 \
		! -user "$owner" -printf '%u %f\n' 2>/dev/null); then
		# find also fails when a path vanishes while it runs, so only an
		# unreadable store counts.
		if [[ ! -r $root/nix/store ]]; then
			warn "store owner" "can't read $root/nix/store"
			return
		fi
	fi
	mapfile -t closure < <(nix --extra-experimental-features nix-command \
		path-info --recursive "$root/nix/var/nix/profiles/default" 2>/dev/null)
	if ((${#closure[@]} > 0)); then
		listing+=$'\n'$(find "${closure[@]}" -mindepth 1 ! -user "$owner" -printf '%u %p\n' 2>/dev/null || true)
	else
		warn "store owner" "can't list the installed Nix's files, so their owner is unknown"
	fi
	count=$(grep -cvE '^(nixbld[0-9]+ |$)' <<<"$listing" || true)
	if ((count > 0)); then
		warn "store owner" "$count paths in the store don't belong to $owner; see Upgrading Nix in nix-config's README"
	elif ((${#closure[@]} > 0)); then
		ok "store paths and the installed Nix owned by $owner"
	fi
}

# check_units NAME [systemctl option...]
check_units() {
	local name=$1 listing failed
	shift
	if ! listing=$(systemctl "$@" list-units --state=failed --plain --no-legend 2>/dev/null); then
		warn "$name" "systemctl can't list them"
		return
	fi
	failed=$(awk '{ printf "%s%s", sep, $1; sep = " " }' <<<"$listing")
	if [[ -n $failed ]]; then
		warn "$name" "failed: $failed"
	else
		ok "$name"
	fi
}

check_reboot() {
	if [[ -e $root/run/reboot-required ]]; then
		warn "reboot" "updates are waiting for one"
	else
		ok "no reboot pending"
	fi
}

check_encryption() {
	local source types
	if ! source=$(findmnt -nvo SOURCE / 2>/dev/null) ||
		! types=$(lsblk -nso TYPE "$source" 2>/dev/null); then
		skip "disk encryption" "can't tell what / is on"
	elif grep -qw crypt <<<"$types"; then
		ok "disk encryption"
	else
		warn "disk encryption" "/ ($source) isn't on an encrypted device"
	fi
}

check_firewall() {
	local conf=$root/etc/ufw/ufw.conf
	if [[ ! -r $conf ]]; then
		skip "firewall" "no ufw here"
	elif ! grep -qiE '^ENABLED="?yes"?[[:space:]]*$' "$conf"; then
		warn "firewall" "ufw is off; run 'sudo ufw enable'"
	elif ! systemctl is-active --quiet ufw.service 2>/dev/null; then
		# Its rules need root to read. The config outlives the package.
		warn "firewall" "ufw is enabled, but its service isn't running"
	else
		ok "firewall"
	fi
}

# agy's sandbox depends on it where unprivileged user namespaces are
# restricted. Whether it is loaded can be read without root, its text can't,
# so the file stands in for that.
check_agy_profile() {
	local sysctl=$root/proc/sys/kernel/apparmor_restrict_unprivileged_userns
	local how="see Antigravity CLI in nix-config's README"
	if [[ ! -r $sysctl || $(<"$sysctl") == 0 ]]; then
		skip "agy AppArmor profile" "not needed here"
	elif [[ -z $(find "$root/sys/kernel/security/apparmor/policy/profiles" -maxdepth 1 -name 'agy.*' 2>/dev/null) ]]; then
		warn "agy AppArmor profile" "not loaded, so agy won't start; $how"
	elif ! cmp -s "$HOST_CHECK_AGY_PROFILE" "$root/etc/apparmor.d/agy"; then
		warn "agy AppArmor profile" "/etc/apparmor.d/agy isn't nix-config's version; $how"
	else
		ok "agy AppArmor profile"
	fi
}

# check_pin NAME FILE HOW: age of the last commit that changed FILE.
check_pin() {
	local name=$1 file=$2 how=$3 changed days
	changed=$(git -C "$HOST_CHECK_CHECKOUT" log -1 --format=%ct -- "$file" 2>/dev/null) || true
	if [[ -z $changed ]]; then
		warn "$name" "no commit of $file in $HOST_CHECK_CHECKOUT"
		return
	fi
	days=$((($(date +%s) - changed) / 86400))
	if ((days > max_pin_days)); then
		warn "$name" "last updated $days days ago; $how"
	else
		ok "$name updated $days days ago"
	fi
}

check_daemon
check_store_owner
check_units "system services"
check_units "user services" --user
check_reboot
check_encryption
check_firewall
[[ -z ${HOST_CHECK_AGY_PROFILE-} ]] || check_agy_profile
if [[ -n ${HOST_CHECK_CHECKOUT-} ]]; then
	check_pin "Neovim plugins" programs/nvim/lazy-lock.json "run :Lazy update"
fi

if ((warnings > 0)); then
	echo "$warnings warning(s) about this machine"
fi
