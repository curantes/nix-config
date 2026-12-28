_: {

  programs.gh = {
    enable = true;
    settings = {
      # Clone over SSH, whose key exchange is post-quantum (programs/ssh.nix).
      git_protocol = "ssh";
    };
  };
}
