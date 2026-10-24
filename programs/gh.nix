{ ... }: {

  programs.gh = {
    enable = true;
    settings = {
      git_protocol = "https";
    };
    # Automatically sets up gh as the git credential helper
    gitCredentialHelper.enable = true;
  };
}
