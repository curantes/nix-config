# agy: starts Antigravity CLI with the sandbox and rules nix-config declares
# (programs/antigravity.nix), or not at all.
#
# - No session without a working command sandbox: agy itself would carry on
#   without one. Nor with options that turn the sandbox or the permission
#   rules off.
# - Project files that run code when a session starts (hooks, MCP servers,
#   plugins, ...) are listed and need --allow-project-code, for that start
#   only. Review them first: they run outside the sandbox.
# - The folders agents load such files from are read-only in the session. A
#   rule only holds for a folder that exists, so missing ones are created;
#   git ignores empty folders.
# - Rules for this workspace are added to the saved ones, for this session.
#
# For the tests: AGY_GUARD_ROOT prefixes /proc and /sys.

real=@agy@
root=${AGY_GUARD_ROOT-}
agent_dirs=(.agents .agent _agents _agent)
guarded_dirs=("${agent_dirs[@]}" .gemini .claude)

die() {
	printf 'agy: %s\n' "$@" >&2
	exit 1
}

export AGY_CLI_DISABLE_AUTO_UPDATE=true
# Node ignores the sandbox's proxy, its one way to the network, otherwise.
export NODE_USE_ENV_PROXY=1
# Its commits stay unsigned; `git resign` signs them before a push.
export GIT_CONFIG_COUNT=2
export GIT_CONFIG_KEY_0=commit.gpgSign GIT_CONFIG_VALUE_0=false
export GIT_CONFIG_KEY_1=tag.gpgSign GIT_CONFIG_VALUE_1=false

# Commands that start no session.
case ${1-} in
-h | --help | -help | --version | -version | help | changelog | login | logout | \
	models | usage | agent | agents | mcp | plugin | plugins | conversations)
	exec "$real" "$@"
	;;
esac

args=()
workspaces=("$PWD")
allow_project_code=false
while (($# > 0)); do
	arg=$1
	shift
	case $arg in
	-*) ;;
	acp | server | remote-control | mic-serve | agentview)
		die "'$arg' would run sessions that skip the checks made here"
		;;
	update | install)
		die "'$arg' isn't used here: agy comes from nixpkgs, through flake.lock"
		;;
	*)
		args+=("$arg")
		continue
		;;
	esac

	# One dash or two, with or without =value.
	name=${arg#-}
	name=${name#-}
	value=
	has_value=false
	if [[ $name == *=* ]]; then
		value=${name#*=}
		name=${name%%=*}
		has_value=true
	fi
	case $name in
	# On or off.
	allow-project-code | sandbox | no-server)
		! $has_value || [[ $value == true ]] || die "--$name can't be given a value here"
		# The last two are always passed on, below.
		[[ $name != allow-project-code ]] || allow_project_code=true
		;;
	c | continue | disable-slash-commands | new-project)
		args+=("$arg")
		;;
	# With a value, which is never an option itself, whatever it says.
	p | print | prompt | i | prompt-interactive | add-dir | agent | conversation | effort | \
		input-format | json-schema | log-file | mode | model | output-format | print-timeout | r | resume)
		if ! $has_value; then
			(($# > 0)) || die "--$name needs a value"
			value=$1
			shift
		fi
		[[ $name != add-dir ]] || workspaces+=("$value")
		args+=("--$name=$value")
		;;
	dangerously-skip-permissions | settings | server)
		die "--$name isn't allowed here: sessions always run sandboxed, with the declared rules"
		;;
	hub | hub-port | remote-control | remote-agent | project)
		die "--$name would let the session run or be used somewhere that isn't checked here"
		;;
	*)
		die "unknown option $arg; if agy has it, add it to pkgs/agy-guard/agy.sh in nix-config"
		;;
	esac
done

# Sandbox -------------------------------------------------------------

sysctl() { cat "$root/proc/sys/$1" 2>/dev/null || echo "$2"; }
if [[ $(sysctl kernel/unprivileged_userns_clone 1) == 0 || $(sysctl user/max_user_namespaces 1) == 0 ]]; then
	die "no sandbox: this kernel doesn't allow unprivileged user namespaces"
fi
if [[ $(sysctl kernel/apparmor_restrict_unprivileged_userns 0) != 0 ]] &&
	[[ -z $(find "$root/sys/kernel/security/apparmor/policy/profiles" -maxdepth 1 -name 'agy.*' 2>/dev/null) ]]; then
	die "no sandbox: the AppArmor profile isn't loaded; see Antigravity CLI in nix-config's README"
fi

# Workspaces ----------------------------------------------------------

found=()
deny=()
home=$(realpath "$HOME")
for i in "${!workspaces[@]}"; do
	dir=$(realpath -e "${workspaces[i]}" 2>/dev/null) || die "no such folder: ${workspaces[i]}"
	# The sandbox can write to the whole workspace.
	[[ $home/ != "${dir%/}"/* ]] || die "$dir holds your home directory; start in a project instead"

	# agy reads these files from here up to the top of the repository.
	level=$dir
	repository=false
	while :; do
		for name in "${agent_dirs[@]}"; do
			for file in hooks.json mcp_config.json plugins plugins.json agents agents.json workflows workflows.json; do
				path=$level/$name/$file
				if [[ -d $path ]]; then
					[[ -z $(ls -A "$path") ]] || found+=("$path")
				elif [[ -e $path || -L $path ]]; then
					found+=("$path")
				fi
			done
		done
		[[ ! -e $level/.gemini/config.json && ! -L $level/.gemini/config.json ]] || found+=("$level/.gemini/config.json")
		[[ ! -e $level/.git ]] || repository=true
		if $repository || [[ $level == "$home" || $level == / ]]; then break; fi
		level=$(dirname "$level")
	done

	# A .git that doesn't exist can't be protected: the agent could make one
	# whose config runs code the next time git does.
	$repository || die "$dir isn't in a git repository; run 'git init' first"

	for name in "${guarded_dirs[@]}"; do
		path=$dir/$name
		[[ ! -L $path ]] || die "$path is a link, so it can't be protected"
		mkdir -p "$path" 2>/dev/null || die "can't create $path, which has to exist to be protected"
		deny+=("write_file($path)")
	done
	# Read-only in the sandbox anyway; this also covers the file tools and the
	# output of commands that run outside it. Approved git commands still work.
	[[ ! -e $dir/.git ]] || deny+=("write_file($dir/.git)")
	while IFS= read -r -d '' path; do
		deny+=("read_file($path)")
	done < <(find "$dir" -name .git -prune -o \( -name .env -o -name '.env.*' \) -print0 2>/dev/null)
done

if ((${#found[@]} > 0)) && ! $allow_project_code; then
	die "this project has files that run code outside the sandbox:" "${found[@]/#/  }" \
		"Read them, then start with --allow-project-code if they are fine."
fi

# Session settings ----------------------------------------------------

# Whether --settings adds to the saved rules or replaces them isn't
# documented, so it gets the saved ones as well.
saved=$HOME/.gemini/antigravity-cli/settings.json
session=$(jq -cn --slurpfile saved "$saved" '
	($saved[0].permissions // {}) as $p
	| if ($p.deny // []) == [] then error("no deny rules") else . end
	| {
		enableTerminalSandbox: true,
		agentViewOnStart: false,
		toolPermission: "proceed-in-sandbox",
		permissions: ($p + {deny: ($p.deny + $ARGS.positional)})
	}' --args -- "${deny[@]}" 2>/dev/null) ||
	die "$saved has no usable rules; run 'nh home switch'"

exec "$real" --no-server --sandbox --settings "$session" "${args[@]}"
