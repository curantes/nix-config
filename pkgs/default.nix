# Local packages not in nixpkgs: the one list behind flake.nix's
# overlays.default and packages. Tests of theirs that `nix flake check`
# runs are listed in checks/default.nix.
{
  callPackage,
  # Skill packs for claude-skills: flake inputs, by pack name.
  claudeSkillSources,
}:
{
  agy-guard = callPackage ./agy-guard { };
  agy-selftest = callPackage ./agy-selftest { };
  cship = callPackage ./cship.nix { };
  claude-check-gate = callPackage ./claude-check-gate { };
  claude-git-guard = callPackage ./claude-git-guard { };
  claude-skills = callPackage ./claude-skills { sources = claudeSkillSources; };
  claude-selftest = callPackage ./claude-selftest { };
  host-check = callPackage ./host-check { };
  sbx-nightly = callPackage ./sbx-nightly { };
}
