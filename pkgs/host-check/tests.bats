#!/usr/bin/env bats
# Tests for host-check. $HOST_CHECK is the built program; default.nix runs
# this file as the package's passthru test (and so `nix flake check`). Fake
# nix, systemctl, findmnt and lsblk on PATH answer from files in $MOCK; the
# files it reads live under $HOST_CHECK_ROOT. setup is a healthy machine.

setup() {
	export HOME=$BATS_TEST_TMPDIR/home MOCK=$BATS_TEST_TMPDIR/mock
	export HOST_CHECK_ROOT=$BATS_TEST_TMPDIR/root
	export HOST_CHECK_NIX_VERSION=2.35.6
	export HOST_CHECK_CHECKOUT=$BATS_TEST_TMPDIR/checkout
	HOST_CHECK_STORE_OWNER=$(id -un)
	export HOST_CHECK_STORE_OWNER
	mkdir -p "$HOME" "$MOCK/bin" "$HOST_CHECK_ROOT"/{nix/store/x-nix,run,etc/ufw}
	echo 'ENABLED=yes' >"$HOST_CHECK_ROOT/etc/ufw/ufw.conf"

	echo 'nix (Nix) 2.35.6' >"$MOCK/nix-version"
	echo '{"url":"daemon","version":"2.35.6"}' >"$MOCK/store-info"
	: >"$MOCK/failed-system"
	: >"$MOCK/failed-user"
	echo /dev/mapper/root >"$MOCK/source"
	printf 'crypt\npart\ndisk\n' >"$MOCK/types"
	mock nix 'case $* in
		--version) cat "$MOCK/nix-version" ;;
		*"store info --json") cat "$MOCK/store-info" ;;
		*"path-info --recursive "*/nix/var/nix/profiles/default) cat "$MOCK/closure" ;;
		*) exit 1 ;;
		esac'
	echo "$HOST_CHECK_ROOT/nix/store/x-nix" >"$MOCK/closure"
	touch "$MOCK/ufw-active"
	mock systemctl 'case $1 in
		is-active) [[ $* == *ufw.service && -e $MOCK/ufw-active ]] ;;
		--user) cat "$MOCK/failed-user" ;;
		*) cat "$MOCK/failed-system" ;;
		esac'
	mock findmnt 'cat "$MOCK/source"'
	mock lsblk '[[ ${!#} == "$(cat "$MOCK/source")" ]] && cat "$MOCK/types"'
	export PATH=$MOCK/bin:$PATH

	export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
	export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
	git init -q "$HOST_CHECK_CHECKOUT"
	commit 1 programs/nvim/lazy-lock.json
}

mock() {
	printf '#!%s\n%s\n' "$BASH" "$2" >"$MOCK/bin/$1"
	chmod +x "$MOCK/bin/$1"
}

# commit DAYS FILE: change FILE in a commit DAYS days old.
commit() {
	local date
	date="$(($(date +%s) - $1 * 86400)) +0000"
	mkdir -p "$(dirname "$HOST_CHECK_CHECKOUT/$2")"
	echo "$RANDOM$RANDOM" >>"$HOST_CHECK_CHECKOUT/$2"
	git -C "$HOST_CHECK_CHECKOUT" add "$2"
	GIT_COMMITTER_DATE=$date git -C "$HOST_CHECK_CHECKOUT" commit -qm "$2" --date "$date"
}

# Exactly one warning, and it matches $1.
only_warning() {
	run "$HOST_CHECK"
	[ "$status" -eq 0 ]
	[ "$(grep -c '^WARN' <<<"$output")" -eq 1 ]
	grep -qE "^WARN $1" <<<"$output"
	[[ $output == *"1 warning(s)"* ]]
}

@test "a healthy machine gets no warnings" {
	run "$HOST_CHECK"
	[ "$status" -eq 0 ]
	[[ $output != *WARN* ]]
	[[ $output != *skip* ]]
	[ "$(grep -c '^ok' <<<"$output")" -eq 8 ]
}

@test "an outdated daemon warns, even when the installed nix is new" {
	echo '{"version":"2.35.1"}' >"$MOCK/store-info"
	only_warning "Nix daemon: 2.35.1 is running, nixpkgs has 2.35.6"
}

@test "versions compare as numbers, and a newer daemon is fine" {
	echo '{"version":"2.35.10"}' >"$MOCK/store-info"
	run "$HOST_CHECK"
	[[ $output == *"ok   Nix daemon 2.35.10"* ]]
}

@test "nixpkgs' patch suffix doesn't make the release look old" {
	HOST_CHECK_NIX_VERSION=2.35.6+1 run "$HOST_CHECK"
	[[ $output == *"ok   Nix daemon 2.35.6"* ]]
	echo '{"version":"2.35.5"}' >"$MOCK/store-info"
	HOST_CHECK_NIX_VERSION=2.35.6+1 only_warning "Nix daemon: 2.35.5"
}

@test "a daemon that doesn't answer warns" {
	: >"$MOCK/store-info"
	only_warning "Nix daemon: 'nix store info' gave no version"
}

@test "Determinate Nix isn't compared with nixpkgs" {
	echo 'nix (Determinate Nix 3.6.2) 2.29.0' >"$MOCK/nix-version"
	echo '{"version":"2.29.0"}' >"$MOCK/store-info"
	run "$HOST_CHECK"
	[[ $output == *"skip Nix daemon: Determinate"* ]]
	[[ $output != *WARN* ]]
}

@test "store paths of another owner warn" {
	mkdir "$HOST_CHECK_ROOT/nix/store/y-glibc"
	HOST_CHECK_STORE_OWNER=0 only_warning "store owner: 2 paths"
}

@test "files of another owner inside the installed Nix warn" {
	touch "$HOST_CHECK_ROOT/nix/store/x-nix/nix"
	HOST_CHECK_STORE_OWNER=0 only_warning "store owner: 2 paths"
}

@test "an installed Nix that can't be listed warns" {
	rm "$MOCK/closure"
	only_warning "store owner: can't list the installed Nix"
	[[ $output != *"owned by"* ]]
}

@test "a missing store warns" {
	rm -r "$HOST_CHECK_ROOT/nix/store"
	only_warning "store owner: can't read"
}

@test "failed user services warn by name" {
	printf 'nh-clean.service loaded failed failed Nh clean (user)\nb.service loaded failed failed B\n' \
		>"$MOCK/failed-user"
	only_warning "user services: failed: nh-clean.service b.service"
}

@test "failed system services warn" {
	echo 'a.service loaded failed failed A' >"$MOCK/failed-system"
	only_warning "system services: failed: a.service"
}

@test "an unreachable user manager warns" {
	rm "$MOCK/failed-user"
	only_warning "user services: systemctl can't"
}

@test "a pending reboot warns" {
	touch "$HOST_CHECK_ROOT/run/reboot-required"
	only_warning "reboot"
}

@test "an unencrypted root warns" {
	echo /dev/sda2 >"$MOCK/source"
	printf 'part\ndisk\n' >"$MOCK/types"
	only_warning "disk encryption: / \(/dev/sda2\)"
}

@test "a firewall that is off warns; without ufw it is skipped" {
	echo 'ENABLED=no' >"$HOST_CHECK_ROOT/etc/ufw/ufw.conf"
	only_warning "firewall"
	rm "$HOST_CHECK_ROOT/etc/ufw/ufw.conf"
	run "$HOST_CHECK"
	[[ $output == *"skip firewall"* && $output != *WARN* ]]
}

@test "an enabled firewall whose service isn't running warns" {
	rm "$MOCK/ufw-active"
	only_warning "firewall: ufw is enabled, but"
}

@test "plugins older than 45 days warn, a newer commit elsewhere doesn't help" {
	rm -rf "$HOST_CHECK_CHECKOUT/.git"
	git init -q "$HOST_CHECK_CHECKOUT"
	commit 46 programs/nvim/lazy-lock.json
	commit 0 README.md
	only_warning "Neovim plugins: last updated 46 days ago"
}

@test "without a checkout the plugins aren't checked" {
	HOST_CHECK_CHECKOUT='' run "$HOST_CHECK"
	[ "$status" -eq 0 ]
	[[ $output != *Neovim* && $output != *WARN* ]]
}

# The machine has agy, with its AppArmor profile installed and loaded.
with_agy() {
	export HOST_CHECK_AGY_PROFILE=$BATS_TEST_TMPDIR/agy.apparmor
	mkdir -p "$HOST_CHECK_ROOT"/{etc/apparmor.d,proc/sys/kernel,sys/kernel/security/apparmor/policy/profiles/agy.7}
	echo 1 >"$HOST_CHECK_ROOT/proc/sys/kernel/apparmor_restrict_unprivileged_userns"
	echo 'profile agy' | tee "$HOST_CHECK_AGY_PROFILE" >"$HOST_CHECK_ROOT/etc/apparmor.d/agy"
}

@test "agy's AppArmor profile: fine, outdated, not loaded, not needed" {
	with_agy
	run "$HOST_CHECK"
	[[ $output == *"ok   agy AppArmor profile"* && $output != *WARN* ]]
	echo 'profile old' >"$HOST_CHECK_ROOT/etc/apparmor.d/agy"
	only_warning "agy AppArmor profile: .*nix-config's version"
	rmdir "$HOST_CHECK_ROOT/sys/kernel/security/apparmor/policy/profiles/agy.7"
	only_warning "agy AppArmor profile: not loaded"
	echo 0 >"$HOST_CHECK_ROOT/proc/sys/kernel/apparmor_restrict_unprivileged_userns"
	run "$HOST_CHECK"
	[[ $output == *"skip agy AppArmor profile"* && $output != *WARN* ]]
}

@test "without agy its profile isn't mentioned" {
	run "$HOST_CHECK"
	[[ $output != *agy* ]]
}
