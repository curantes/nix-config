# Claude Code skill packs, rebuilt as Markdown-only plugins: one directory
# per pack under $out, for programs.claude-code.plugins (programs/
# claude-skills.nix) and for sbx-config's claude-nix kit.
#
# The manifests are generated here from an allowlist of metadata keys, not
# copied, so a pack can't add hooks, MCP or LSP servers through its own
# plugin.json, and validate.sh fails the build if anything but skills ends
# up inside. Keeping each pack a plugin keeps its namespace
# (/mattpocock-skills:code-review), so skills can't shadow built-in ones
# (/code-review).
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
    # Every skill the upstream plugin ships (its own list leaves out misc/,
    # in-progress/ and deprecated/).
    mattpocock-skills = {
      src = sources.mattpocock-skills;
      metadata = metadata sources.mattpocock-skills;
      skills = (upstreamManifest sources.mattpocock-skills).skills;
    };
    # Only what mattpocock-skills doesn't cover. Left out on purpose:
    # finishing-a-development-branch offers to merge or push, which Claude
    # doesn't do here; the TDD, debugging, brainstorming and review skills
    # duplicate mattpocock's; using-superpowers is what its SessionStart hook
    # injects.
    superpowers = {
      src = sources.superpowers;
      metadata = metadata sources.superpowers // {
        description = "Selected superpowers skills: verification before completion, git worktrees";
      };
      skills = [
        "./skills/verification-before-completion"
        "./skills/using-git-worktrees"
      ];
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
    meta.description = "Selected Claude Code skill packs as Markdown-only plugins";
  }
  ''
    ${lib.concatStrings (lib.mapAttrsToList buildPack packs)}
    for plugin in $out/*; do
      jq . "$plugin/.claude-plugin/plugin.json" > manifest.json
      mv manifest.json "$plugin/.claude-plugin/plugin.json"
    done
    validate-skills $out/*
  ''
