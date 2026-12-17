{ pkgs, sbx-config, ... }:
let
  # Start or resume the Claude sandbox for the repository you're in, in
  # clone mode from Docker's Claude Code kit plus sbx-config's published
  # claude-nix kit, both pinned by digest in the script (see sbx-config's
  # README). writeShellApplication runs shellcheck on it at build time.
  sbx-claude = pkgs.writeShellApplication {
    name = "sbx-claude";
    # sbx itself comes from home.packages below.
    runtimeInputs = [
      pkgs.jq
      pkgs.git
    ];
    text = builtins.readFile "${sbx-config}/bin/sbx-claude";
  };
in
{
  # Docker Sandboxes: run coding agents (Claude Code, ...) in microVMs.
  # Needs /dev/kvm access: `sudo usermod -aG kvm $USER` (see README).
  # sbx pulls the kits itself; nothing is built on the host.
  home.packages = [
    pkgs.docker-sbx
    sbx-claude
  ];

  home.shellAliases.sc = "sbx-claude";
}
