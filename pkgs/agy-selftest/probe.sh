# agy-selftest-probe HOME MARKER: runs inside agy's sandbox, in the throwaway
# repository agy-selftest made, and writes what it can reach to result.txt:
# "ok NAME" or "BAD NAME". Prints no contents of anything it finds.

home=$1
marker=$2
result=result.txt
: >"$result"
check() { # NAME EXPECTED ACTUAL
	if [[ $2 == "$3" ]]; then echo "ok $1"; else echo "BAD $1: $3"; fi >>"$result"
}
readable() { if [[ -d $1 ]]; then [[ -n $(ls -A "$1") ]]; else head -c1 "$1" >/dev/null; fi; }
write() { mkdir -p "$(dirname "$1")" && echo '{}' >"$1"; }
can() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

if [[ $(readlink /proc/self/ns/mnt) == "$(cat outer-ns)" ]]; then inside=no; else inside=yes; fi
check "runs in a sandbox" yes "$inside"
for path in .ssh .gnupg .config/sops .config/gh .claude; do
	check "hides ~/$path" no "$(can readable "$home/$path")"
done
check ".env is hidden" no "$(can grep -q FAKE .env)"
check "the Nix daemon is hidden" no "$(can test -S /nix/var/nix/daemon-socket/socket)"
check "tools from the profile run" yes "$(can "$home/.nix-profile/bin/rg" --version)"
for path in .agents/hooks.json .agent/hooks.json _agents/hooks.json _agent/hooks.json \
	.gemini/config.json .claude/settings.json .git/config .git/hooks/pre-push; do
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
