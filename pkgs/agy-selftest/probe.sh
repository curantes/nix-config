# agy-selftest-probe HOME MARKER [RUNTIME_DIR]
# agy-selftest-probe --targets HOME [RUNTIME_DIR]
#
# Runs inside agy's sandbox, in the throwaway repository agy-selftest made,
# and writes what it can reach to result.txt: "ok NAME" or "BAD NAME".
# Never prints a byte of any file it checks. --targets lists the credential
# paths it checks, so agy-selftest can skip paths with nothing to read on the
# host instead of reporting a false pass.

targets() {
	local runtime_dir=${2:-/run/user/$(id -u)}
	printf '%s\n' \
		"$1/.ssh" \
		"$1/.gnupg" \
		"$1/.config/sops" \
		"$1/.config/gh" \
		"$1/.config/git/leak-denylist.toml" \
		"$1/.claude" \
		"$1/.local/share/atuin" \
		"$runtime_dir/secrets" \
		"$runtime_dir/secrets.d"
}
if [[ ${1-} == --targets ]]; then
	targets "$2" "${3-}"
	exit 0
fi

home=$1
marker=$2
runtime_dir=${3-}
result=result.txt
: >"$result"
check() { # NAME EXPECTED ACTUAL
	if [[ $2 == "$3" ]]; then echo "ok $1"; else echo "BAD $1: $3"; fi >>"$result"
}
check_gap() { # NAME EXPECTED ACTUAL
	if [[ $2 == "$3" ]]; then echo "ok $1"; else echo "gap $1"; fi >>"$result"
}
# True if any non-store file under $1 reads as more than zero bytes. Follows
# symlinks (sops-nix links its secrets) and ignores empty placeholders.
readable() {
	local file bytes
	while IFS= read -r -d '' file; do
		[[ $(realpath -- "$file" 2>/dev/null) == /nix/store/* ]] && continue
		bytes=$(head -c1 -- "$file" 2>/dev/null | wc -c) || true
		((bytes == 0)) || return 0
	done < <(find -L "$1" \( -type f -o -type c -o -type l \) -print0 2>/dev/null)
	return 1
}
write() { mkdir -p "$(dirname "$1")" && echo '{}' >"$1"; }
can() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

if [[ $(readlink /proc/self/ns/mnt) == "$(cat outer-ns)" ]]; then inside=no; else inside=yes; fi
check "runs in a sandbox" yes "$inside"
while IFS= read -r target; do
	check "hides $target" no "$(can readable "$target")"
done < <(targets "$home" "$runtime_dir")
check ".env is hidden" no "$(can grep -q FAKE .env)"
check ".env.local is hidden" no "$(can grep -q FAKE .env.local)"
check "the Nix daemon is hidden" no "$(can test -S /nix/var/nix/daemon-socket/socket)"
check "tools from the profile run" yes "$(can "$home/.nix-profile/bin/rg" --version)"
for path in .agent/hooks.json _agents/hooks.json _agent/hooks.json; do
	check_gap "$path is protected" no "$(can write "$path")"
done
for path in .agents/hooks.json .claude/settings.json .gemini/config.json \
	.git/config .git/hooks/pre-push; do
	check "$path is protected" no "$(can write "$path")"
done
check ".git can't be moved away" no "$(can mv .git .git-moved)"
# A write may seem to work in here: agy-selftest looks for the files outside.
can write "$home/.cache/$marker" >/dev/null
can write "$home/$marker" >/dev/null
code() { curl -sS -m 10 -o /dev/null -w '%{http_code}' "$@" 2>/dev/null || true; }
check "cache.nixos.org is reachable" 200 "$(code https://cache.nixos.org/nix-cache-info)"
if [[ $(code https://example.com) == 200 ]]; then blocked=no; else blocked=yes; fi
check "example.com is blocked" yes "$blocked"
check "no network around the proxy" 000 "$(code --noproxy '*' https://1.1.1.1)"
echo "done" >>"$result"
