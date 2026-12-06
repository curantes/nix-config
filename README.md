# nix-config

Nix flake + [home-manager](https://github.com/nix-community/home-manager)
configuration for my Ubuntu machines. Everything in the home directory
(CLI tools, shell, git, neovim, ghostty, starship, Claude Code, fonts)
is declared here; apt only provides what needs root or system GPU drivers.

## Layout

```
flake.nix          inputs, one homeConfiguration per machine (mkHome),
                   overlay + packages for pkgs/, checks
hosts/<host>.nix   per-machine: profiles to import, stateVersion, git
                   email, sops, ...
users/<user>.nix   per-person: git name, ...
profiles/          bundles of programs a host opts into
  base.nix           shell, git, neovim, starship, CLI tools (every host)
  desktop.nix        ghostty, zed, GNOME extensions, fonts, clipboard
  dev.nix            Claude Code, Docker Sandboxes
programs/          one module per program
.github/           CI: `nix flake check` on PRs and pushes
renovate.json      weekly flake.lock update PR
pkgs/              local packages not in nixpkgs (`nix build .#cship`)
secrets/           sops-encrypted secrets (purple only)
```

| Configuration            | Machine          | Notes                       |
| ------------------------ | ---------------- | --------------------------- |
| `curantes@purple`        | personal laptop  | sops secrets, personal email |
| `matthias.eliasson@work` | work laptop      | no sops                     |

`home-manager switch` picks `$USER@$(hostname)`, then `$USER`, so the
bare-username fallbacks select the right config on either machine.

## Bootstrap a new machine

1. System packages that stay on apt:

   ```bash
   sudo apt install git curl podman meld build-essential bubblewrap
   ```

   Ghostty is not on this list: it is installed from nixpkgs by
   `programs/ghostty.nix` (see the GPU step after the first activation).
   `bubblewrap` is used by the Claude Code sandbox.

2. Install Nix (multi-user) and enable flakes:

   ```bash
   sh <(curl -L https://nixos.org/nix/install) --daemon
   mkdir -p ~/.config/nix
   echo 'experimental-features = nix-command flakes' > ~/.config/nix/nix.conf
   ```

   Open a new shell afterwards so `nix` is on `PATH`.

3. Clone the repo. It is private and `gh` is not installed yet, so use a
   temporary one:

   ```bash
   nix run nixpkgs#gh -- auth login
   nix run nixpkgs#gh -- repo clone curantes/nix-config ~/.config/home-manager
   ```

4. **purple only:** restore the age key to `~/.config/sops/age/keys.txt`
   from its offline backup (never commit it). Without it, sops-nix
   cannot decrypt `secrets/secrets.yaml`.

5. First activation (later runs just use `hms`):

   ```bash
   nix run home-manager -- switch --flake ~/.config/home-manager
   ```

   If it complains about existing files (`~/.bashrc`, `~/.profile`, ...),
   move them aside or add `-b backup`. If the hostname has no
   `user@host` entry, it falls back to the bare username.

   Nix GUI apps such as Ghostty need the host's OpenGL drivers linked
   to `/run/opengl-driver`. When that is missing or outdated, the
   activation prints a `sudo .../non-nixos-gpu-setup` command; run it
   once.

6. Docker Sandboxes (`sbx`) needs KVM, and the Nix-installed `docker`
   CLI talks to rootless podman's socket (`programs/sbx.nix`):

   ```bash
   sudo usermod -aG kvm "$USER"
   systemctl --user enable --now podman.socket
   ```

7. Log in again so the session picks up the new `PATH`, fonts, shell
   and `kvm` group. Run `gh auth login` again with the now-installed
   `gh`, then `sbx login`.

8. Create the leak-guard denylist. `programs/leak-guard.nix` installs a
   global git hook that runs `gitleaks` on staged changes, commit
   messages and pushed commits in repos whose remote is under
   `github.com/curantes/`. Without the denylist those repos refuse to
   commit and push. It is a gitleaks config kept outside every repo, so
   the names it protects are never committed:

   ```toml
   # ~/.config/git/leak-denylist.toml
   [extend]
   useDefault = true # keep gitleaks' built-in credential rules

   [[rules]]
   id = "private-names"
   description = "Names that must never reach a public repo"
   regex = '''(?i)\b(name-one|name-two)\b'''
   ```

   Don't set `core.hooksPath` in a clone: a repo-level value overrides
   the global one and disables the guard. To opt a single repo out, run
   `git config leakguard.enabled false` in it.

9. **work only:** employer-specific values stay out of this repo. Set
   the git email in an unmanaged file that `programs/git.nix` includes:

   ```bash
   git config --file ~/.config/git/config.local user.email "<work address>"
   ```

## Day to day

| Alias        | Does                                              |
| ------------ | ------------------------------------------------- |
| `hms`        | `nh home switch --ask`: build, show package diff, confirm |
| `nfu`        | update flake inputs (`flake.lock`)                |
| `nup`        | `nfu`, then `hms`                                 |
| `hml`        | list generations                                  |
| `nix-clean`  | `nh clean user`: keep 7 days / last 5 generations, GC |

Old generations are also cleaned weekly by the `nh-clean` systemd user
timer.

New files must be `git add`ed before `hms` sees them: flakes only read
tracked files.

`nix flake check` builds every machine's configuration, so run it after
a change to shared modules to catch breakage on the other machine. CI
(`.github/workflows/check.yml`) runs it on every PR and push to `main`.

## Updates

Renovate (`renovate.json`) opens a PR every Monday that refreshes
`flake.lock`, and keeps the GitHub Actions in the workflow pinned and
current. Merge it once the check is green, then on each machine:

```bash
git pull && hms
```

Every machine that pulls gets the same versions. `nup` still works for
an update you need right away; commit and push `flake.lock` afterwards
so the other machine follows.

Not covered by Renovate: neovim plugins (`programs/nvim/lazy-lock.json`,
update with `:Lazy update`) and `pkgs/cship.nix` (see the bump note in
the file).

## Adding a machine

1. Create `hosts/<host>.nix`: import the profiles it needs
   (`../profiles/base.nix` always; skip `desktop.nix` on a headless
   machine), set `home.stateVersion` to the current release and set
   `programs.git.settings.user.email` (or leave it out and use
   `~/.config/git/config.local` when the address must not be committed).
2. Add an entry to `homes` in `flake.nix`:

   ```nix
   "<username>@<host>" = {
     username = "<username>";   # login name
     host = "<host>";           # hosts/<host>.nix
     user = "matthias";         # users/<user>.nix
     system = "x86_64-linux";
   };
   ```

3. For sops on that machine: generate a key with `age-keygen`, add its
   public key to `.sops.yaml`, run `sops updatekeys secrets/secrets.yaml`
   on a machine that can already decrypt, and import
   `../programs/sops.nix` from the host file.

## Adding a person

Create `users/<user>.nix` with what follows the person rather than the
machine (at least `programs.git.settings.user.name`) and reference it as
`user` in their `homes` entries.

## Repository settings

GitHub settings live in the repo too: `.github/rulesets/*.json` and
`scripts/apply-repo-settings.sh`, which applies them and every other
setting below. Edit the files, merge, then run it (needs `gh` with
admin rights):

```bash
scripts/apply-repo-settings.sh
```

- `main` ruleset: no deletion or force-push, changes only by PR with
  `flake-check` green and up to date, linear history, rebase merges
  only, no bypass. To push past it in an emergency, disable the ruleset
  in the web UI and re-run the script afterwards.
- Merged branches are deleted; no auto-merge, so Renovate PRs are
  reviewed.
- Actions: read-only token, can't approve PRs, actions must be pinned
  to a full commit SHA.
- Dependabot alerts on (Renovate reads them), Dependabot update PRs off.
- Secret scanning and push protection once the repo is public.

On a private repo GitHub Free doesn't enforce rulesets or offer secret
scanning; the script says so and applies the rest.
