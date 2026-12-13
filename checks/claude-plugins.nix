# Checks a home configuration's Claude Code personal plugins
# (<configDir>/skills/<name>/.claude-plugin) the way Claude Code loads them:
# a plugin resolves to its real folder, and every symlink in it, and every
# path its manifest lists, must resolve inside that folder, or Claude Code
# refuses it ("Path escapes plugin directory") and the plugin loads only
# partly. Before checking the configuration, the checker must reject a
# plugin laid out the way that broke (each entry a link to another store
# path), so a checker that accepts everything fails too.
{
  lib,
  runCommand,
  jq,
}:
name: home:
let
  inherit (home.config.home) homeDirectory;
  claude = home.config.programs.claude-code;
  inHome = lib.hasPrefix "${homeDirectory}/" claude.configDir;
  configDir = lib.removePrefix "${homeDirectory}/" claude.configDir;
  # With the packs on, a missing skills directory means the check looked in
  # the wrong place, not that there's nothing to check.
  expectPlugins = home.config.nix-config.claude-code.skills.enable && claude.enable;
in
assert lib.assertMsg (!expectPlugins || inHome)
  "checks/claude-plugins.nix: programs.claude-code.configDir (${claude.configDir}) is outside the home directory";
runCommand "claude-plugins-${lib.replaceStrings [ "@" ] [ "-" ] name}"
  { nativeBuildInputs = [ jq ]; }
  ''
    # check_plugins DIR: check every plugin folder in DIR; print problems.
    check_plugins() {
      local plugin manifest real link target skills skill file found status=0
      for plugin in "$1"/*; do
        manifest=$plugin/.claude-plugin/plugin.json
        [[ -f $manifest ]] || continue
        real=$(realpath "$plugin")
        # jq -e alone would also fail a manifest without skills (no output).
        if ! jq -e 'type == "object"' "$manifest" >/dev/null 2>&1 ||
          ! skills=$(jq -r '.skills // [] | if type == "array" then .[] else . end' "$manifest"); then
          echo "$plugin: unreadable manifest"
          status=1
          continue
        fi
        while IFS= read -r link; do
          target=$(realpath -m "$link")
          if [[ $target != "$real"/* ]]; then
            echo "$plugin: ''${link#"$real"/} points outside the plugin, to $target"
            status=1
          fi
        done < <(find "$real" -type l)
        while IFS= read -r skill; do
          [[ -n $skill ]] || continue
          target=$(realpath -m "$real/$skill")
          # A listed path is a skill folder, or a folder of skill folders.
          found=false
          for file in "$target/SKILL.md" "$target"/*/SKILL.md; do
            if [[ -f $file ]]; then
              found=true
              break
            fi
          done
          if [[ $target != "$real"/* || $found == false ]]; then
            echo "$plugin: manifest path $skill isn't a skill inside the plugin ($target)"
            status=1
          fi
        done <<<"$skills"
      done
      return $status
    }

    # The checker rejects the layouts that broke or could: entries linked
    # elsewhere, and a manifest that doesn't parse.
    mkdir -p broken/skills/pack/.claude-plugin elsewhere/skills/alpha
    echo '---' > elsewhere/skills/alpha/SKILL.md
    echo '{"name": "pack", "skills": ["./skills/alpha"]}' > broken/skills/pack/.claude-plugin/plugin.json
    ln -s "$PWD/elsewhere/skills" broken/skills/pack/skills
    if check_plugins broken/skills >/dev/null; then
      echo "check_plugins accepted a plugin whose skills link out of it" >&2
      exit 1
    fi
    mkdir -p truncated/skills/pack/.claude-plugin truncated/skills/pack/skills/alpha
    echo '---' > truncated/skills/pack/skills/alpha/SKILL.md
    echo '{"name": "pack", "skills": [' > truncated/skills/pack/.claude-plugin/plugin.json
    if check_plugins truncated/skills >/dev/null; then
      echo "check_plugins accepted a manifest that isn't JSON" >&2
      exit 1
    fi
    # ... and accepts a valid one, listing a folder of skills.
    echo '{"name": "pack", "skills": "./skills"}' > truncated/skills/pack/.claude-plugin/plugin.json
    check_plugins truncated/skills

    plugins=${home.config.home-files}/${configDir}/skills
    if [[ -d $plugins ]]; then
      check_plugins "$plugins"
    elif ${lib.boolToString expectPlugins}; then
      echo "no plugins in $plugins, though skill packs are enabled" >&2
      exit 1
    fi
    touch $out
  ''
