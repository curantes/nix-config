# Checks a home configuration's declared Antigravity CLI settings and
# permissions: sandbox on, safe mode, every shared credential path,
# /run/user, leak-denylist and workspace-relative paths denied, git network
# commands denied, allow list matches the exact declared rules (no broad
# read_file/write_file/command/read_url rules), plain unwrapped
# pkgs.antigravity-cli package, session variables set as expected, and
# host-added allow rules propagate to agy-selftest.
{
  lib,
  runCommand,
  jq,
}:
name: home:
let
  agy = home.config.programs.antigravity-cli;
  inherit (home.config.nix-config) agents;
  agySkillsEnabled = home.config.nix-config.antigravity.skills.enable or false;
  homeDir = home.config.home.homeDirectory;
  sessionVars = home.config.home.sessionVariables;
  expectedDeny =
    map (path: "read_file(${homeDir}/${lib.removeSuffix "/" path})") (
      agents.credentials
      ++ [
        ".claude/"
        ".config/git/leak-denylist.toml"
      ]
    )
    ++ [
      "read_file(/run/user)"
      "write_file(${homeDir}/.cache)"
      "write_file(.git)"
      "write_file(.agents)"
      "write_file(.agent)"
      "write_file(_agents)"
      "write_file(_agent)"
      "write_file(.gemini)"
      "write_file(.claude)"
      "read_file(.env)"
      "command(git push)"
      "command(git pull)"
      "command(git fetch)"
    ];
  expectedAllow =
    map (command: "command(${command})") agents.ghReadOnly
    ++ map (host: "read_url(${host})") agents.allowedHosts
    ++ map (path: "read_file(${path})") [
      "/nix/store"
      "/nix/var/nix/profiles"
      "${homeDir}/.nix-profile"
      "${homeDir}/.local/state/nix/profiles"
    ];
  # Mirror how home-manager merges `permissions` and `settings.permissions`
  # via `lib.recursiveUpdate`, so the checks below validate the effective
  # permissions written to settings.json and passed to agy-selftest.
  mergedPermissions = lib.recursiveUpdate (lib.optionalAttrs (agy.permissions != null) (
    lib.filterAttrs (_: value: value != null) agy.permissions
  )) (agy.settings.permissions or { });
  findSelftest =
    h:
    lib.getExe (
      lib.findFirst (
        p: (p.pname or (lib.getName p)) == "agy-selftest"
      ) (throw "agy-selftest not found") h.config.home.packages
    );
  # A host flake extending permissions.allow appends via the module system,
  # whereas settings.permissions.allow overrides permissions.allow via
  # `lib.recursiveUpdate` (mirroring home-manager). Both must propagate to
  # agy-selftest's baseline without recursion errors.
  extendedPerm = home.extendModules {
    modules = [
      {
        programs.antigravity-cli.permissions.allow = [ "read_url(registry.example.internal)" ];
      }
    ];
  };
  extendedSettings = home.extendModules {
    modules = [
      {
        programs.antigravity-cli.settings.permissions.allow = [ "read_url(mirror.example.internal)" ];
      }
    ];
  };
in
assert lib.assertMsg ((agy.package.pname or (lib.getName agy.package)) == "antigravity-cli")
  "checks/antigravity-settings.nix: expected unwrapped antigravity-cli package, got ${lib.getName agy.package}";
assert lib.assertMsg (
  (sessionVars.AGY_CLI_DISABLE_AUTO_UPDATE or null) == "true"
) "checks/antigravity-settings.nix: AGY_CLI_DISABLE_AUTO_UPDATE must be \"true\"";
assert lib.assertMsg
  (
    if agySkillsEnabled then
      (sessionVars.NODE_USE_ENV_PROXY or null) == "1"
    else
      !(sessionVars ? NODE_USE_ENV_PROXY)
  )
  "checks/antigravity-settings.nix: unexpected NODE_USE_ENV_PROXY for skills.enable = ${lib.boolToString agySkillsEnabled}";
runCommand "antigravity-settings-${lib.replaceStrings [ "@" ] [ "-" ] name}"
  {
    nativeBuildInputs = [ jq ];
    settings = builtins.toJSON agy.settings;
    permissions = builtins.toJSON mergedPermissions;
    expectedAllow = builtins.toJSON expectedAllow;
    expectedDeny = builtins.toJSON expectedDeny;
    agyBin = lib.getExe agy.package;
    extendedPermSelftest = findSelftest extendedPerm;
    extendedSettingsSelftest = findSelftest extendedSettings;
    passAsFile = [
      "settings"
      "permissions"
      "expectedAllow"
      "expectedDeny"
    ];
  }
  ''
    jq -e '
      .enableTerminalSandbox == true
      and .toolPermission == "proceed-in-sandbox"
      and .agentMode == "accept-edits"
      and .agentViewOnStart == false
    ' "$settingsPath" >/dev/null || {
      echo "Antigravity CLI settings failed safety check:" >&2
      cat "$settingsPath" >&2
      exit 1
    }

    missing=$(jq -r --slurpfile want "$expectedDenyPath" \
      '($want[0] - (.deny // []))[]' "$permissionsPath")
    if [[ -n $missing ]]; then
      printf 'Antigravity CLI permissions.deny missing:\n%s\n' "$missing" >&2
      exit 1
    fi

    # Compare the whole allow list against expectedAllow (catches unexpected
    # read_file(/), write_file(...), command(...), or read_url(...) rules).
    extra_allow=$(jq -r --slurpfile ok "$expectedAllowPath" \
      '((.allow // []) - $ok[0])[]' "$permissionsPath")
    if [[ -n $extra_allow ]]; then
      printf 'Antigravity CLI permissions.allow has unexpected rule(s):\n%s\n' \
        "$extra_allow" >&2
      exit 1
    fi

    # Also verify every command(...) rule is a narrow gh subcommand (never
    # bare `command(gh)`, `gh api`, `gh auth ...`, `gh attestation ...`).
    bad_commands=$(jq -r '
      (.allow // [])
      | map(select(startswith("command(")))
      | map(select(
          (test("^command\\(gh [a-z]+( [a-z]+)?\\)$") | not)
          or test("^command\\(gh (api|auth|attestation)\\b")
        ))
      | .[]
    ' "$permissionsPath")
    if [[ -n $bad_commands ]]; then
      printf 'Antigravity CLI permissions.allow has overly broad command rule(s):\n%s\n' \
        "$bad_commands" >&2
      exit 1
    fi

    if [[ $agyBin != *-antigravity-cli-[0-9]*/bin/agy || $agyBin == *-wrapped-* ]]; then
      echo "expected unwrapped nixpkgs antigravity-cli binary, got $agyBin" >&2
      exit 1
    fi

    grep -qF 'read_url(registry.example.internal)' "$extendedPermSelftest" || {
      echo "agy-selftest baseline did not include host-added permissions.allow rule" >&2
      exit 1
    }
    grep -qF 'read_file(/nix/store)' "$extendedPermSelftest" || {
      echo "agy-selftest baseline lost read_file(/nix/store) when host added permissions.allow" >&2
      exit 1
    }
    grep -qF 'read_url(mirror.example.internal)' "$extendedSettingsSelftest" || {
      echo "agy-selftest baseline did not include host-added settings.permissions.allow rule" >&2
      exit 1
    }

    touch $out
  ''
