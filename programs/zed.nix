{ pkgs, ... }:
{
  # Zed needs Vulkan; like Ghostty it finds the host's GPU drivers
  # through targets.genericLinux.gpu. The binary is called `zeditor`.
  # Themed by programs/catppuccin.nix (theme, icons).
  programs.zed-editor = {
    enable = true;

    # Installed on first start; add languages here rather than in the UI.
    extensions = [
      "nix"
      "toml"
    ];

    # On Zed's PATH only. Same Nix tooling as neovim.nix.
    extraPackages = [
      pkgs.nil
      pkgs.nixfmt
    ];

    # Merged into a writable settings.json, so changes made in Zed's UI
    # still save; keys declared here win on the next switch.
    # All settings: https://zed.dev/docs/configuring-zed
    userSettings = {
      # Updates come from nixpkgs, not Zed's own updater.
      auto_update = false;

      telemetry = {
        diagnostics = false;
        metrics = false;
      };

      buffer_font_family = "UbuntuMono Nerd Font";
      buffer_font_size = 16;
      terminal.font_family = "UbuntuMono Nerd Font";

      languages.Nix.language_servers = [
        "nil"
        "!nixd"
      ];
      lsp.nil.initialization_options.formatting.command = [ "nixfmt" ];
    };
  };
}
