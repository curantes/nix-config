{ pkgs, ... }:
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
  ];

  home.sessionVariables.DOCKER_HOST = "unix://\${XDG_RUNTIME_DIR}/podman/podman.sock";
}
