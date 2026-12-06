# OpenSSH client config (~/.ssh/config). The client itself is the system's
# (apt), so FIDO keys and the desktop's ssh-agent work as usual.
_: {
  programs.ssh = {
    enable = true;

    # No catch-all `Host *` block: OpenSSH's own defaults apply.
    enableDefaultConfig = false;

    # Unmanaged, per-machine hosts and keys (~/.ssh/config.local). It is
    # included before the blocks below, and ssh uses the first value it
    # finds, so it can override them.
    includes = [ "config.local" ];

    settings."github.com" = {
      User = "git";
      # Post-quantum hybrid key exchange only: fail rather than fall back
      # to a classical one. Needs OpenSSH >= 9.9.
      KexAlgorithms = "mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com";
    };
  };
}
