# Claude Code skill packs, rebuilt as skills-only plugins: one directory
# per pack under $out, for programs.claude-code.plugins (programs/
# claude-skills.nix) and for sbx-config's claude-nix kit.
#
# The manifests are generated here from an allowlist of metadata keys, not
# copied, so a pack can't add hooks, MCP or LSP servers through its own
# plugin.json, and validate.sh fails the build if anything but skills ends
# up inside. Keeping each pack a plugin keeps its namespace
# (/mattpocock-skills:pr), so skills can't shadow built-in ones.
#
# sources: the packs' repositories (flake inputs, flake = false).
{
  lib,
  runCommand,
  writeShellApplication,
  coreutils,
  findutils,
  gawk,
  gnugrep,
  jq,
  yq-go,
  bats,
  sources,
}:
let
  metadataKeys = [
    "name"
    "version"
    "description"
    "author"
    "homepage"
    "repository"
    "license"
    "keywords"
  ];
  upstreamManifest = src: lib.importJSON "${src}/.claude-plugin/plugin.json";
  metadata = src: lib.filterAttrs (key: _: lib.elem key metadataKeys) (upstreamManifest src);

  packs = {
    # Only the skills in use: the interview (grill-me runs grilling) and the
    # PR template. The rest covers what Claude Code or the model does
    # without them (code review, TDD, debugging, research) or assumes an
    # issue tracker workflow that isn't used here.
    mattpocock-skills = {
      src = sources.mattpocock-skills;
      metadata = metadata sources.mattpocock-skills // {
        description = "Selected mattpocock skills: grilling and PR descriptions";
      };
      skills = [
        "./skills/productivity/grill-me"
        "./skills/productivity/grilling"
        "./skills/engineering/pr"
      ];
    };

    # Security audits of a whole codebase, or of one change. Its scripts need
    # node, which programs/claude-skills.nix installs. Upstream ships no
    # plugin manifest, so the metadata is written here.
    cloudflare-skills = {
      src = sources.security-audit-skill;
      metadata = {
        description = "Cloudflare's security audit skill";
        author.name = "Cloudflare";
        homepage = "https://github.com/cloudflare/security-audit-skill";
        license = "MIT";
      };
      skills = [ "./skills/security-audit" ];
    };
  };

  validate = writeShellApplication {
    name = "validate-skills";
    runtimeInputs = [
      coreutils
      findutils
      gawk
      gnugrep
      jq
      yq-go
    ];
    text = builtins.readFile ./validate.sh;
  };

  buildPack =
    name: pack:
    let
      manifest = builtins.toJSON (
        pack.metadata
        // {
          inherit name;
          skills = map (skill: "./skills/${baseNameOf skill}") pack.skills;
        }
      );
    in
    ''
      mkdir -p $out/${name}/.claude-plugin $out/${name}/skills
      ${lib.concatMapStrings (skill: ''
        cp -r --no-preserve=mode ${pack.src}/${skill} $out/${name}/skills/
      '') pack.skills}
      cat > $out/${name}/.claude-plugin/plugin.json <<'EOF'
      ${manifest}
      EOF
    '';
in
runCommand "claude-skills"
  {
    nativeBuildInputs = [
      jq
      validate
    ];
    passthru = {
      inherit validate;
      plugins = lib.attrNames packs;
      # Folder of each skill under $out, for agents without plugins.
      skills = lib.concatMapAttrs (
        name: pack:
        lib.listToAttrs (
          map (skill: lib.nameValuePair (baseNameOf skill) "${name}/skills/${baseNameOf skill}") pack.skills
        )
      ) packs;
      tests.validate =
        runCommand "validate-skills-tests"
          {
            nativeBuildInputs = [
              bats
              jq
            ];
          }
          ''
            export VALIDATE=${lib.getExe validate}
            bats --print-output-on-failure ${./tests.bats}
            touch $out
          '';
    };
    meta.description = "Selected Claude Code skill packs as skills-only plugins";
  }
  ''
    ${lib.concatStrings (lib.mapAttrsToList buildPack packs)}
    for plugin in $out/*; do
      jq . "$plugin/.claude-plugin/plugin.json" > manifest.json
      mv manifest.json "$plugin/.claude-plugin/plugin.json"
    done
    validate-skills $out/*
  ''
