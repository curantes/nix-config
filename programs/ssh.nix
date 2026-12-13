# OpenSSH client config (~/.ssh/config). The client itself is the system's
# (apt), so FIDO keys and the desktop's ssh-agent work as usual.
{ config, lib, ... }:
let
  # Post-quantum hybrid key exchanges, ML-KEM (NIST FIPS 203) first. Needs
  # OpenSSH >= 9.9 for mlkem768x25519; servers from 8.5 have sntrup761.
  postQuantumKex = lib.concatStringsSep "," [
    "mlkem768x25519-sha256"
    "sntrup761x25519-sha512"
    "sntrup761x25519-sha512@openssh.com"
  ];
in
{
  options.nix-config.ssh.requirePostQuantum = lib.mkEnableOption ''
    post-quantum key exchange for every SSH host: connections to servers
    that only offer classical ones fail instead of falling back. OpenSSH
    (>= 10.1) already prefers ML-KEM and warns on a classical exchange;
    this makes the warning an error. Override a host that can't do it in
    ~/.ssh/config.local, e.g. `Host old-nas` + `KexAlgorithms
    curve25519-sha256`. github.com is post-quantum only either way
  '';

  config.programs.ssh = {
    enable = true;

    # OpenSSH's own defaults apply, apart from the catch-all block that
    # requirePostQuantum adds.
    enableDefaultConfig = false;

    # Unmanaged, per-machine hosts and keys (~/.ssh/config.local). It is
    # included before the blocks below, and ssh uses the first value it
    # finds, so it can override them.
    includes = [ "config.local" ];

    settings = {
      "github.com" = {
        User = "git";
        # Fail rather than fall back to a classical key exchange.
        KexAlgorithms = postQuantumKex;
      };
    }
    # Rendered last, after every other block.
    // lib.optionalAttrs config.nix-config.ssh.requirePostQuantum {
      "*".KexAlgorithms = postQuantumKex;
    };
  };
}
