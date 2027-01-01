# host-check: warns about what this machine needs below home-manager (an old
# Nix daemon, failed services, a pending reboot, ...). `hms` runs it after a
# switch (programs/shell.nix).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.nix-config) checkout;
in
{
  home.packages = [
    # Built here rather than taken from the flake overlay, so the module
    # works in flakes that import it without applying the overlay.
    (pkgs.callPackage ../pkgs/host-check {
      # nixpkgs gets Nix's security fixes, and flake.lock moves weekly.
      nixVersion = lib.getVersion config.nix.package;
      checkout = if checkout == null then "" else checkout;
      # The option comes with the dev profile, which a home may not import.
      agyProfile =
        lib.optionalString (config.nix-config.antigravity.enable or false)
          "${../pkgs/agy-guard/agy.apparmor}";
    })
  ];
}
