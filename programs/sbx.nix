{ pkgs, sbx-config, ... }:
let
  # Start or resume the Claude sandbox for the repository you're in, in
  # clone mode from the claude-nix template (see sbx-config's README).
  # writeShellApplication runs shellcheck on it at build time.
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
  #
  # The docker CLI talks to rootless podman (apt) through its API socket,
  # so `docker build` works for sbx templates without a root daemon.
  # No buildx plugin on purpose: podman's API has no BuildKit, and the
  # CLI falls back to the classic builder without it.
  home.packages = [
    pkgs.docker-sbx
    pkgs.docker-client
    sbx-claude
  ];

  home.shellAliases.sc = "sbx-claude";

  home.sessionVariables.DOCKER_HOST = "unix://\${XDG_RUNTIME_DIR}/podman/podman.sock";
}
