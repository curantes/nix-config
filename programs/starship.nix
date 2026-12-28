_: {
  programs.starship = {
    enable = true;

    # The settings below are merged over the preset; programs/catppuccin.nix
    # sets its palette.
    presets = [ "catppuccin-powerline" ];
    settings = {
      # The preset's format plus $nix_shell and $direnv.
      format = "[](red)$os$username[](bg:peach fg:red)$directory[](bg:yellow fg:peach)$git_branch$git_status[](fg:yellow bg:green)$nix_shell$direnv$c$rust$golang$nodejs$bun$php$java$kotlin$haskell$python[](fg:green bg:sapphire)$conda[](fg:sapphire bg:lavender)$time[ ](fg:lavender)$cmd_duration$line_break$character";

      nix_shell = {
        symbol = "";
        style = "bg:green";
        format = "[[ $symbol( $state) ](fg:crust bg:green)]($style)";
      };

      direnv = {
        disabled = false;
        symbol = "▼";
        style = "bg:green";
        format = "[[ $symbol$loaded/$allowed ](fg:crust bg:green)]($style)";
      };

      package.disabled = true;
    };
  };
}
