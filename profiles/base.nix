# Baseline for every host: shell, git, editor, prompt and CLI tools.
# Nothing here needs a graphical session.
{
  config,
  pkgs,
  ...
}:

{
  imports = [
    ../programs/shell.nix
    ../programs/gh.nix
    ../programs/git.nix
    ../programs/neovim.nix
    ../programs/starship.nix
    # Also themes the CLI tools above (bat, delta, fzf, starship, ...).
    ../programs/catppuccin.nix
    ../programs/nh.nix
    ../programs/nix.nix
    ../programs/ssh.nix
    ../programs/leak-guard.nix
  ];

  # Hooks are installed everywhere so repos' own hooks keep running; which
  # remotes are guarded is up to the host (programs.leak-guard.guardedRemotes).
  programs.leak-guard.enable = true;

  home.packages = with pkgs; [
    # Encryption tools
    age
    sops

    # Global CLI tools
    glow
    ast-grep
    ripgrep
    fd
    htop
    nixfmt
    ugrep
    trivy

    # Rust rewrites; findutils/diffutils shadow GNU find/xargs/diff/cmp,
    # coreutils binaries are prefixed (uutils-ls, ...) and don't
    uutils-coreutils
    uutils-findutils
    uutils-diffutils
  ];

  home.sessionPath = [
    "${config.home.homeDirectory}/.local/bin"
  ];

  targets.genericLinux.enable = true;
  programs.home-manager.enable = true;
}
