# Validates a home configuration's declared Claude Code settings against the
# SchemaStore schema pinned below. Claude Code ignores keys it doesn't know,
# so a misspelt or misplaced setting (a sandbox rule at the top level, say)
# would otherwise be silently dropped. The schema allows unknown top-level
# keys, so those are compared against its list separately.
#
# Bump the pin when Claude Code gains settings this repo uses: take the
# latest commit touching src/schemas/json/claude-code-settings.json in
# SchemaStore/schemastore, set hash to lib.fakeHash, rebuild, copy the hash.
{
  lib,
  runCommand,
  fetchurl,
  check-jsonschema,
  jq,
}:
let
  rev = "5e3e9063eb6dc7aec2bbe2cbbf851533610af7b7"; # 2026-11-28
  schema = fetchurl {
    name = "claude-code-settings.schema.json";
    url = "https://raw.githubusercontent.com/SchemaStore/schemastore/${rev}/src/schemas/json/claude-code-settings.json";
    hash = "sha256-H7fVciYosxxgjKXC+GpD/7CSz+4yqbhzv6eAxuC4aT0=";
  };
in
name: settings:
# Home names hold "@", which derivation names can't.
runCommand "claude-settings-${lib.replaceStrings [ "@" ] [ "-" ] name}"
  {
    nativeBuildInputs = [
      check-jsonschema
      jq
    ];
    settings = builtins.toJSON settings;
    passAsFile = [ "settings" ];
  }
  ''
    check-jsonschema --default-filetype json --schemafile ${schema} "$settingsPath"
    unknown=$(jq -r --slurpfile s ${schema} \
      '(keys - ($s[0].properties | keys))[]' "$settingsPath")
    if [[ -n $unknown ]]; then
      echo "Claude Code settings keys unknown to the schema:" $unknown >&2
      exit 1
    fi
    touch $out
  ''
