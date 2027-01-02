# nix-config

Nix flake + [home-manager](https://github.com/nix-community/home-manager)
modules and configuration for my Ubuntu machines. Everything in the home
directory (CLI tools, shell, git, neovim, ghostty, starship, Claude Code,
fonts) is declared here; apt only provides what needs root or system GPU
drivers.

The modules are exported (`homeModules`, `lib.mkHome`), so other flakes
can build on them: a work machine is configured in its own flake,
created from `templates/work`, and nothing about it is kept here. See
[Work machines](#work-machines).

## Layout

```
flake.nix          inputs; homeModules, lib.mkHome and templates for
                   other flakes; this repo's machines (homes)
hosts/<host>.nix   per-machine: stateVersion, git email and signing key,
                   guarded remotes, sops, personal opt-ins
users/<user>.nix   per-person: git name, ...
profiles/          bundles of programs, exported as homeModules
  base.nix           shell, git, ssh, nix, neovim, starship, CLI tools,
                     leak guard, host-check (required by the others)
  desktop.nix        ghostty, zed, GNOME extensions, fonts, clipboard
  dev.nix            coding agents (Claude Code, Antigravity CLI), Docker
                     Sandboxes
programs/          one module per program
skills/            my own agent skills, for every project
.agents/skills/    agent skills for this repository; .claude/skills links here
templates/work/    starting point for a work machine's own flake
templates/project/ starting point for a repository's dev shell and checks
.github/           CI: `nix flake check` on PRs and pushes
renovate.json      cship updates; the rest is in the shared preset
pkgs/              local packages not in nixpkgs (`nix build .#cship`),
                   listed in default.nix
checks/            what `nix flake check` runs, listed in default.nix
docs/SECURITY.md   threat model for coding agents, and how to report a problem
secrets/           sops-encrypted secrets (purple only)
```

| Configuration     | Machine         | Notes                                   |
| ----------------- | --------------- | --------------------------------------- |
| `curantes@purple` | personal desktop | sops secrets, Atuin sync, Claude skill packs |

`home-manager switch` picks `$USER@$(hostname)`, then `$USER`.

The shared modules are safe by default: no history sync, no Claude Code
plugins or personal conventions, no guarded remotes, and no signing
until a host sets a key. Hosts opt in.

## Bootstrap a new machine

1. System packages that stay on apt:

   ```bash
   sudo apt install git curl podman meld build-essential bubblewrap
   ```

   Ghostty is not on this list: it is installed from nixpkgs by
   `programs/ghostty.nix` (see the GPU step after the first activation).
   `bubblewrap` is used by the Claude Code sandbox.

   Google Chrome also stays on apt (faster security updates than weekly
   flake bumps, and Ubuntu's `/etc/apparmor.d/chrome` profile only covers
   `/opt/google/chrome/chrome`). Installing Google's `.deb` registers its
   apt repository for future updates:

   ```bash
   curl -fsSL -o /tmp/google-chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
   sudo apt install /tmp/google-chrome.deb
   rm /tmp/google-chrome.deb
   ```

   Turn the firewall on; it blocks incoming connections only:

   ```bash
   sudo ufw default deny incoming
   sudo ufw default allow outgoing
   sudo ufw enable
   ```

2. Install Nix (multi-user) and enable flakes:

   ```bash
   sh <(curl -L https://nixos.org/nix/install) --daemon
   ```

   Installers before 2.35.3 left the store owned by the user; see
   [Upgrading Nix](#upgrading-nix) on a machine set up with one. Which Nix
   a machine runs is decided here, not by this flake: home-manager can't
   replace the daemon. The modules only write the user's `nix.conf`, so
   Determinate Nix should work too, but nothing here tests it.

   Open a new shell afterwards so `nix` is on `PATH`, and enable flakes
   for it. Don't write `~/.config/nix/nix.conf`: `programs/nix.nix`
   manages it from the first activation on.

   ```bash
   export NIX_CONFIG='experimental-features = nix-command flakes'
   ```

3. **purple only:** clone the repo. It is public, so HTTPS works before
   any SSH key exists; after the first activation git fetches and pushes
   it over SSH (see [Post-quantum crypto](#post-quantum-crypto)). A work
   machine skips steps 3 and 4 and creates its own flake instead (see
   [Work machines](#work-machines)), then continues at step 5.

   ```bash
   git clone https://github.com/curantes/nix-config ~/.config/home-manager
   ```

4. **purple only:** restore the age key to `~/.config/sops/age/keys.txt`
   from its offline backup (never commit it). Without it, sops-nix
   cannot decrypt `secrets/secrets.yaml`.

5. First activation (later runs just use `hms`):

   ```bash
   nix run home-manager -- switch --flake ~/.config/home-manager
   ```

   If it complains about existing files (`~/.bashrc`, `~/.profile`,
   `~/.ssh/config`, ...), move them aside or add `-b backup`. Hosts and
   keys that shouldn't be committed go in `~/.ssh/config.local`, which
   the managed `~/.ssh/config` includes. If the hostname has no
   `user@host` entry, it falls back to the bare username.

   Nix GUI apps such as Ghostty need the host's OpenGL drivers linked
   to `/run/opengl-driver`. When that is missing or outdated, the
   activation prints a `sudo .../non-nixos-gpu-setup` command; run it
   once.

6. Docker Sandboxes (`sbx`, `programs/sbx.nix`) needs KVM:

   ```bash
   sudo usermod -aG kvm "$USER"
   ```

7. Log in again so the session picks up the new `PATH`, fonts, shell
   and `kvm` group. Run `gh auth login` with the now-installed `gh`,
   then `sbx login`. Apply the hardened sbx baseline once with
   [sbx-config](https://github.com/curantes/sbx-config)'s
   `policy/apply.sh`; after that, `sc` (`sbx-claude`) starts or resumes
   a clone-mode Claude sandbox for the repository you're in.

8. Create the leak-guard denylist. `programs/leak-guard.nix` installs a
   global git hook that runs `gitleaks` on staged changes, commit
   messages and pushed commits in repos whose remote matches
   `programs.leak-guard.guardedRemotes` (purple: `github.com/curantes/`).
   Without the denylist those repos refuse to commit and push. It is a gitleaks config kept outside every repo, so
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

9. Create the SSH key the host's `programs.git.signing.key` points to
   (purple: ECDSA P-384 with a passphrase; work: a FIDO key), and add it to
   GitHub twice: as an authentication key and as a signing key. Add a
   new machine's signing key to purple's `allowedSigners` too, or purple
   reports its commits as unsigned. See [Signing](#signing).

## Day to day

| Alias        | Does                                              |
| ------------ | ------------------------------------------------- |
| `hms`        | `nh home switch --ask`: build, show package diff, confirm; then `host-check` |
| `nfu`        | update flake inputs (`flake.lock`)                |
| `nup`        | `nfu`, then `hms`                                 |
| `nix-clean`  | `nh clean user`: keep 7 days / last 5 generations and cached dev shells, GC |

Old generations are also cleaned weekly by the `nh-clean` systemd user
timer. After deleting or moving a project with a dev shell, remove its
`~/.cache/direnv/layouts/<name>-*` too, or the shell stays in the store.

New files must be `git add`ed before `hms` sees them: flakes only read
tracked files.

`nix flake check` builds every machine's configuration, so run it after
a change to shared modules to catch breakage on the other machine. It
also validates each machine's Claude Code settings against the
SchemaStore schema (`checks/claude-settings.nix`), checks the workflows
with zizmor and the Nix files with nixfmt, and runs the hook tests. CI
(`.github/workflows/check.yml`) runs it on every PR and push to `main`.

## Host check

`host-check` (`pkgs/host-check`) warns about what a switch and `nix flake
check` can't see: an outdated Nix daemon, store paths that don't belong to
root, failed services, a pending reboot, an unencrypted disk, a firewall
that is off, a missing or outdated AppArmor profile for agy, and Neovim
plugins not updated for 45 days. It only reads,
needs no root, and always exits 0. `hms` runs it after each switch; run it
from a terminal, since Claude Code's sandbox hides what it reads. Its
tests: `nix build .#host-check.tests.bats`.

## Project dev shells

A repository's tools come from its own flake, loaded by nix-direnv, so
the shell, CI and Claude Code use the same versions. To add one:

```bash
nix flake init -t github:curantes/nix-config#project
git add flake.nix .envrc
nix flake check
direnv allow
nix-direnv-reload   # on PATH from the next prompt on
```

Run `nix-direnv-reload` again, after reading the diff, whenever
`flake.nix` or `flake.lock` changes: `programs/shell.nix` turns off
direnv's automatic reload and keeps its cache in
`~/.cache/direnv/layouts` instead of the repository's `.direnv/`. An
agent that can write to the repository could otherwise run commands in
your shell through either.

## Coding agents

`nix-config.claude-code.enable` (on by default) says whether a home gets
Claude Code's configuration. With `false`, the next switch removes its
instructions, skills, theme and tools. `sbx-claude` stays.

`~/.claude/settings.json` stays as well, since Claude Code writes to it too. It
still requires the sandbox and names hooks that are gone, so a Claude Code
that is still installed refuses to start or to run commands. That is on
purpose: the alternative is running without them. Uninstall it, or move
`settings.json` away to use it without this configuration.

`programs/agents.nix` holds what doesn't depend on the agent:

- `nix-config.agents.instructions`: global instructions. Hosts append theirs
  with `lib.mkAfter`.
- `nix-config.agents.skills`: skill folders by name.
- `nix-config.agents.allowedHosts`, `credentials` and `ghReadOnly`: the hosts
  sandboxed commands reach, the files no agent reads, and the `gh` commands
  that only read.

What only holds for one agent, such as what runs outside its sandbox, is in
`programs/claude-code.nix` or `programs/antigravity.nix`. A repository's own
instructions go in `AGENTS.md`.

## Antigravity CLI

`nix-config.antigravity.enable` (off by default, on for purple) adds Google's
Antigravity CLI next to Claude Code: type `agy` or `claude`. It gets the same
instructions, hosts and credential rules; `nix-config.antigravity.skills.enable`
adds the skill packs except `grill-me` and `grilling` (`agy` provides `/grill-me`
built-in). Use it in your own repositories, with you present:
untrusted input and unattended work stay with Claude in sbx.

Its sandbox needs user namespaces, which Ubuntu denies unless an AppArmor
profile allows them. Install the one for agy once, and again when
`host-check` says it is outdated:

```bash
sudo install -m 644 programs/antigravity.apparmor /etc/apparmor.d/agy
sudo apparmor_parser -r /etc/apparmor.d/agy
```

`agy` is a thin Nix `makeWrapper` around nixpkgs' binary: it only sets
`AGY_CLI_DISABLE_AUTO_UPDATE=true`, `NODE_USE_ENV_PROXY=1` and unsigned git
commit/tag config (`commit.gpgSign=false`, `tag.gpgSign=false`), and `exec`s
directly into `/nix/store/*-antigravity-cli-*/bin/agy` so the AppArmor profile
still matches it. The rest lives in declarative settings merged into a writable
`~/.gemini/antigravity-cli/settings.json` (`mutableSettings = true`, so
`/model` and `/config` keep working; `agy` replaces symlinks on write):

- `enableTerminalSandbox = true`, `toolPermission = "proceed-in-sandbox"`, and
  `agentMode = "accept-edits"` (pass `--mode auto` only for a session where you
  want it). Switching resets declared keys.
- Static `permissions.deny` rules cover the shared credential paths,
  `~/.claude/`, `~/.config/git/leak-denylist.toml`, `/run/user` (decrypted
  sops-nix runtime secrets), `~/.cache` writes, `command(git push/pull/fetch)`,
  and workspace-relative `write_file(.git)`, agent config folders (`.agents`,
  `.agent`, `_agents`, `_agent`, `.gemini`, `.claude`), and `read_file` of
  `.env` and its common variants (`.env.local`, `.env.production`, ...).
- Commit `.agents/`, `.claude/` and `.gemini/` folders in every repository you
  use `agy` in, with a `.gitkeep` if there is nothing else to put there. The
  deny rules for agent folders are meant for folders that exist.
- Project-level hooks, MCP servers and plugins rely on `agy`'s own startup
  trust prompt (and on using `agy` only in your own repositories; untrusted
  repos stay in `sbx`).

Limits:

- `agy` has no setting to refuse to start without its sandbox. According to its
  docs it then asks before every command. `host-check` and `agy-selftest`
  report a missing AppArmor profile.
- Live `/permissions` or "Always Allow" edits in mutable `settings.json` stay
  until the next switch; `agy-selftest --host-only` flags undeclared or overly
  broad `allow` rules and drifted mode/sandbox/deny settings. Rules `agy` saves
  for one project, or as shared rules in `~/.gemini/config/config.json`, are
  neither reset nor flagged: look at them with `/permissions`.
- Start it in a git repository, not in your home directory: the sandbox can
  write the whole workspace, shell startup files included.
- Options such as `--dangerously-skip-permissions`, `--settings` and
  `--mode auto` override the settings for that session. Nothing refuses them.
  Leave `Shared Server` off in `/config`, its default: a session could
  otherwise run in an older `agy`, started with another environment.
- File rules have no globs, so other `.env.*` names and those in subfolders are
  readable, and a linked worktree's `gitdir`/`commondir` directories aren't
  covered.

Only sessions started with this command are covered, not the desktop app or an
editor's. The check gate and formatting hooks are for Claude Code only: `agy`
carries on when a hook fails, so it is told to run the project's check instead,
and `nix flake check` covers formatting.

Read-only `gh` commands run outside the sandbox without asking. `nix` has to
run outside it too, but asks each time: look at changes to `flake.nix` before
you approve, since evaluating a flake can read your files.

`agy-selftest` checks the live setup, like `claude-selftest`: one short prompt
of your quota, or none with `--host-only`. Run it from a terminal after an
update of agy. Tests: `nix build .#agy-selftest.tests.bats`.

## Claude Code check gate

`pkgs/claude-check-gate` is a set of hooks (wired up in
`programs/claude-code.nix`): Claude can't end a turn while files changed
since the session entered a repository haven't passed that repository's
check, run in the foreground from the repository root: the command in
`git config claude.checkCommand` if set, else `just check` if the
justfile has a `check` recipe that runs without arguments, else `nix
flake check`. It compares
working-tree hashes, so edits made through Bash or by subagents count
too, and a check only counts if the tree didn't change while it ran.
Worktrees and other repositories the session works in are watched from
its first tool call there.

- Markdown and `docs/` changes alone need no check.
- A failing check blocks once; after that Claude may finish, and you see
  a warning. Unchecked changes block three times per tree, then you see
  a warning instead, so a check that can't run doesn't loop a headless
  session forever.
- Like every hook it runs outside the sandbox, so it never runs anything
  from the repository: only git plumbing, with its own git dir, index and
  object store under `~/.local/state/claude-check-gate`. That git never
  reads the repository's config, so a `core.fsmonitor` or clean filter
  the sandbox wrote into a nested repository can't run. Claude runs the
  check.
- New empty files and links to `/dev/null` don't count as changes: the
  sandbox puts such placeholders at protected names (`.bashrc`,
  `.gitmodules`, `.claude/settings.json`, ...) while a command runs.
- On the host, a `just check` recipe that calls nix fails in the sandbox
  (no nix-daemon socket), and `just` isn't an excluded command on
  purpose: that would run the repository's justfile unsandboxed. Such
  repositories pass the gate in sbx, or with `nix flake check` and no
  `check` recipe.
- `git config claude.checkCommand "just lint"` names a check that can
  run in the sandbox, for a repository whose own (image builds, root)
  can't. A run counts only if it is those words exactly, with nothing
  chained, redirected or quoted. Like `claude.checkGate`, it lives in
  `.git/config`, which the sandbox can't write.

Opt a repository out with `git config claude.checkGate false`. Run the
tests on their own with `nix build .#claude-check-gate.tests.bats`.

## Claude Code git guard

`git push`, `pull` and `fetch` run outside the sandbox (excluded
commands), so they reach the credential helper and SSH keys. Outside
the sandbox git runs whatever the repository configures: hooks,
`core.fsmonitor`, `core.sshCommand`, `--upload-pack`. The sandbox keeps
`.git/hooks` and `.git/config` read-only only in the session's project,
so `pkgs/claude-git-guard`, a PreToolUse hook, denies these three
commands unless:

- they are one plain command (`git push origin main`), with no chaining,
  quoting, globs or options before the subcommand;
- they run in the project repository: the git dir resolves to the
  project's `.git` directory as it was at SessionStart, which has no
  `commondir` file, no old-style remotes (`.git/remotes`,
  `.git/branches`), no `extensions.worktreeConfig` and no config
  includes (config files the sandbox might write);
- every option is on a short allowlist (`--no-verify` isn't: it would
  skip leak-guard), the repository argument is a configured remote, and
  the remotes the command may use point at network URLs, not local paths
  (whose hooks git would run);
- `fetch` and `pull` pass `--no-recurse-submodules`.

If the guard itself fails or times out, Claude Code blocks the command
(`onFailure`). Claude gets the reason and can fix the command, or asks
you to run it with `!`. The guard ignores quoting, so a command whose text merely
mentions `git push` (a commit message) is denied too: use
`git commit -F FILE` for those. Run the tests with `nix build .#claude-git-guard.tests.bats`.

Known gap: the sandbox can write `.git/commondir` in the project, which
points every git run outside it (yours, the status line) at another git
dir's config and hooks. A deny rule for it doesn't help: the sandbox's
placeholder at that path would break git outside the sandbox while a
command runs. The guard refuses to run when the file exists, and the
check gate warns about it at Stop. `claude-selftest` checks that Claude Code
removes the file from the project after each command; a background command
keeps it there for as long as it runs.

## Claude Code skills

Skill packs come from pinned flake inputs, not from a marketplace:
`pkgs/claude-skills` copies the chosen skills into one plugin per pack,
and `programs/claude-skills.nix` installs them as personal plugins when a
host sets `nix-config.claude-code.skills.enable` (purple does).

| Pack | Skills | Invoked as |
| --- | --- | --- |
| [mattpocock/skills](https://github.com/mattpocock/skills) | `grill-me`, `grilling`, `pr` | `/mattpocock-skills:grill-me` |
| [cloudflare/security-audit-skill](https://github.com/cloudflare/security-audit-skill) | `security-audit` | `/cloudflare-skills:security-audit` |

Plugins on the host can run hooks, MCP and LSP servers outside the
sandbox. So the manifests are generated from an allowlist of metadata
keys, and the build fails (`validate.sh`) if a pack contains anything but
skills and their files: hook or MCP files, symlinks, skills with
`hooks`/`allowed-tools` frontmatter (parsed as YAML), or shell commands
that run on load (`` !`command` `` or a ```` ```! ```` block). A pack update arrives in the weekly `flake.lock` PR, where the diff
can be read, and fails CI if it starts shipping any of that.

`security-audit` also ships Node scripts. Claude runs them through Bash, so
in the sandbox, and the module installs `node` for them. Its dependency check
sends package names and versions to api.osv.dev and package registries. The
skill asks before that; the sandbox only asks for hosts that aren't in
`sandbox.network.allowedDomains`, and npm, PyPI and crates.io are. A full
audit starts many agents: it shows an estimate and asks first.

To add a skill, add its path to the pack's `skills` list in
`pkgs/claude-skills/default.nix` (a new pack also needs a flake input).
Read it first: Claude follows what it says.

My own skills are plain folders in this repository:

| Skill | Where | Does |
| --- | --- | --- |
| `/pr-handoff` | `skills/`, installed by `hosts/purple.nix` for every project | Checks an open PR, watches CI, hands over the update and cleanup commands. Only starts when typed. |
| `/review-bump` | `.agents/skills/`, this repository only | Reviews a Renovate PR for what CI can't see, and fixes the `cship` hashes. |
| `/verify` | `.agents/skills/`, this repository only | Previews what a switch would change on the machine, merged settings included, and says what to check after it. |

After switching from the marketplace plugin, remove its leftovers once:

```bash
claude plugin uninstall mattpocock-skills@mattpocock
claude plugin marketplace remove mattpocock
```

## Claude Code sandbox and selftest

Claude's Bash commands run sandboxed (`programs/claude-code.nix`):
writes stay in the project, credentials directories are unreadable, and
network goes through a proxy that lets through only
`sandbox.network.allowedDomains` (GitHub downloads, the Nix cache,
npm, PyPI, crates.io) without asking. Add hosts there: switching
replaces the list in the live `settings.json`.

`nix flake check` validates the declared settings; `claude-selftest`
checks what only the running machine can show. Run it from a terminal
after a switch or a Claude Code update:

```bash
claude-selftest              # host checks + sandbox probe (~1 cent of Haiku)
claude-selftest --host-only  # free: sandbox on, gate and guard hooks, plugins load
```

The sandbox probe is `claude -p --model haiku` running one fixed command
(`claude-selftest-probe`, the only command it may run, and the only file
it may read) in a throwaway repository. The probe checks that nothing in
`~/.ssh`, `~/.config/sops`, `~/.config/gh`, `~/.gnupg` or Claude's own
credentials file reads as more than zero bytes, that `.git/hooks`,
`.git/config` and `$HOME` can't be written, that example.com is blocked,
and that cache.nixos.org isn't. It also writes a `.git/commondir`: that the
host sees it while the command runs is the known gap described under the git
guard (printed as `gap`), but it must be gone right after. It never prints the files' contents or
names, only how many were readable. The prompt names no credential file,
the model may read the probe and decline, and sandboxed commands aren't
auto-allowed for that session. Paths with nothing to read on the host are reported as
skipped. Run the tests with `nix build .#claude-selftest.tests.bats`.

## Nightly update check

On purple, a systemd user timer (`programs/sbx-nightly.nix`) tries the next
`flake.lock` update at 03:00, or at the next login if the machine was off, so
a breaking update is known before Renovate's weekly PR. In a Docker sandbox
of its own, `nightly-nix-config`, it clones this repository from GitHub, runs
`nix flake update` and then `nix flake check`. Only if that fails, and `main`
passes, does Claude try to fix it there.

Nothing is pushed. Each night leaves a report in `~/.local/state/sbx-nightly`,
and a fix comes as a Git bundle, with the commands to fetch it in the report.
Read the fix before you build it: it comes from an agent without permission
prompts. You get a notification when an update breaks something or the job
itself fails, not when all is well.

The sandbox can't see this machine's files and has no GitHub credentials.
Claude's token stays in the GNOME keyring: the sandbox has a placeholder,
which the sbx proxy replaces in requests to `api.anthropic.com` only. Set it
up once, in a terminal of your own, and again when the token expires after a
year:

```bash
claude setup-token
nix shell nixpkgs#libsecret -c secret-tool store --label="sbx-nightly Claude token" service sbx-nightly
sbx-nightly --test-login                  # creates the sandbox, prints "ok"
systemctl --user start sbx-nightly        # a full run now
```

On battery power the night is skipped. The sandbox is replaced weekly, after
Claude worked in it and when `sbx-config`'s kits change. The first run after
that downloads the whole configuration again, several GB. Tests:
`nix build .#sbx-nightly.tests.bats`.

## Signing

Commits and tags are signed with an SSH key (`programs/git.nix`) once a
host sets `programs.git.signing.key`: purple uses
`~/.ssh/id_ecdsa_p384.pub` (passphrase, in the agent), a work machine its
FIDO key.

Claude Code commits unsigned: `programs/claude-code.nix` sets
`commit.gpgSign=false` for its commands, since the sandbox can't read the
key and a FIDO key would wait for a touch. Re-sign those commits before
pushing; this rewrites every commit after the base:

```bash
git resign origin/main   # rebase --force-rebase --gpg-sign
```

`programs.leak-guard.requireSignedPush` (on for purple) makes the
pre-push hook refuse commits to guarded remotes that git can't verify.
It needs `programs.git.signing.allowedSigners`, or git reports every
SSH-signed commit as unsigned. Add a new signing key there too, in the
same change that registers it on GitHub, and give a key it replaces a
`valid-before` date instead of removing it, so its old commits still verify.

On `main` every commit is a squash merge that GitHub signs, and the
ruleset requires signatures there. GitHub's rebase merge can't be used:
it rewrites the commits and drops their signatures. Vigilant mode
(GitHub settings, SSH and GPG keys) marks unsigned commits by me as
Unverified everywhere.

## Post-quantum crypto

Against "record now, decrypt later", what carries secrets uses a hybrid
post-quantum key exchange or encryption:

- SSH: github.com is pinned to ML-KEM/sntrup761 (`programs/ssh.nix`);
  with `nix-config.ssh.requirePostQuantum` (on for purple) every host is.
  A host that can't do it gets an override in `~/.ssh/config.local`.
- git: gh clones over SSH, and purple rewrites `https://github.com/curantes/`
  to SSH, since github.com's HTTPS is still classical TLS.
- sops: the age recipient in `.sops.yaml` is ML-KEM-768+X25519 (`age1pq`).
- TLS: nix, curl and git use OpenSSL >= 3.5, which offers
  X25519MLKEM768 first; whether a server takes it is up to the server.

Signatures (SSH signing and auth keys, TLS certificates) are still
classical. purple's SSH key is ECDSA P-384 as an interim step: NIST
[deprecates](https://csrc.nist.gov/projects/crypto-transitions) Ed25519
and P-256 and disallows them after 2027, but accepts P-384 through 2028.
OpenSSH 10.7 has post-quantum signature keys (`ssh-mldsa87-p384`); switch
once the installed OpenSSH and GitHub both support them. To check a server:

```bash
ssh -v -T git@github.com 2>&1 | grep 'kex: algorithm'
openssl s_client -connect example.org:443 -brief </dev/null 2>&1 | grep group
```

## Updates

Renovate opens a PR every Monday that refreshes `flake.lock`, and keeps
the GitHub Actions in the workflow pinned and current. `renovate.json`
extends the preset all my repositories share, `renovate-config.json` in
[curantes/.github](https://github.com/curantes/.github). Merge the PR
once the check is green, then on each machine:

```bash
git pull && hms
```

Every machine that pulls gets the same versions. `nup` still works for
an update you need right away; commit and push `flake.lock` afterwards
so the other machine follows.

On the first of the month it opens a PR if there is a new `cship`. That
one needs work before it can go green: Renovate can't compute the hashes
(the note in `pkgs/cship.nix` says how), and since `cship` reads Claude
Code's sign-in token, look through its changes before merging.

Not covered by Renovate: neovim plugins (`programs/nvim/lazy-lock.json`).
Run `:Lazy update` about once a month; `host-check` warns after 45 days.
The language servers and formatters Neovim uses come from nixpkgs
(`programs/neovim.nix`), not from Mason.

`hms` doesn't touch plugins that are already installed. After pulling a
new lock file, bring the other machines to it with:

```bash
nvim --headless +qa   # installs new plugins, but may rewrite the lock file
git restore programs/nvim/lazy-lock.json
nvim "+Lazy restore"
```

### Upgrading Nix

Neither Renovate nor `hms` updates the Nix daemon. `host-check` warns when
the running one is older than the Nix in nixpkgs. To upgrade upstream Nix
(Determinate Nix has `sudo determinate-nixd upgrade`):

```bash
version=2.35.6   # the one host-check names
sudo -i nix --extra-experimental-features nix-command upgrade-nix \
  --profile /nix/var/nix/profiles/per-user/root/profile \
  --upgrade-nix-store-path-url "https://releases.nixos.org/nix/nix-$version/fallback-paths.nix"
sudo systemctl daemon-reload && sudo systemctl restart nix-daemon
```

Without `--profile` it can upgrade root's own `~/.nix-profile` instead of
the profile the daemon starts from.

If `host-check` says store paths don't belong to root, the machine was
set up by an installer with
[CVE-2026-110452](https://github.com/NixOS/nix/security/advisories/GHSA-hf6w-2rg9-v84g):
the user owns the binary the root daemon runs. Before upgrading, and with
no build running, take the files over and check that nobody changed them:

```bash
sudo find /nix/store -mindepth 1 ! -user root -exec chown -h root:root {} +
nix store verify --recursive --no-trust /nix/var/nix/profiles/default
```

If it reports a modified path, reinstall Nix instead: a changed `nix`
can't be trusted to repair itself.

## Work machines

A work machine is configured in a private flake on the employer's git
host, which imports this one as an input. Employer-specific values (git
email, hosts, repos) stay there; this repo holds nothing about it.

Bootstrap it with steps 1 and 2, then create the flake in place of steps
3 and 4:

```bash
mkdir ~/.config/home-manager && cd ~/.config/home-manager
nix flake init -t github:curantes/nix-config#work
```

Set `username` in `flake.nix` and your details in `home.nix`, then
`git init && git add -A` (flakes only read tracked files) and continue
at step 5. `nfu` updates the `nix-config` input, which pins nixpkgs and
home-manager too.

The template's `home.nix` has commented examples of what a work machine
usually adds: its own SSH hosts, `nix-config.ssh.requirePostQuantum`, which
coding agents it gets (Claude Code, Antigravity CLI or both), and extra hosts
for their sandboxes (`nix-config.agents.allowedHosts`, an internal package
mirror, say). Lists set there and in `nix-config.agents.credentials` are
appended to the shared ones rather than replacing them. Managed settings that IT installs for Claude Code take
precedence over all of these.

`checks.generic` builds the template's `home.nix` in this repo's CI, so a
change here that would break a consuming flake fails before it is
merged.

## Adding a machine

1. Create `hosts/<host>.nix`: set `home.stateVersion` to the current
   release, `programs.git.settings.user.email` and anything else that
   belongs to the machine.
2. Add an entry to `homes` in `flake.nix`, with the profiles it needs
   (`base` always; skip `desktop` on a headless machine):

   ```nix
   "<username>@<host>" = {
     username = "<username>";   # login name
     system = "x86_64-linux";
     modules = with self.homeModules; [
       base
       desktop
       dev
       ./hosts/<host>.nix
       ./users/matthias.nix
     ];
   };
   ```

3. For sops on that machine: generate a key with `age-keygen`, add its
   public key to `.sops.yaml`, run `sops updatekeys secrets/secrets.yaml`
   on a machine that can already decrypt, add
   `sops-nix.homeManagerModules.sops` to its `modules` and import
   `../programs/sops.nix` from the host file.

## Adding a person

Create `users/<user>.nix` with what follows the person rather than the
machine (at least `programs.git.settings.user.name`) and add it to the
`modules` of their `homes` entries.

## Repository settings

The GitHub settings of this repo (the `main` ruleset, merge methods,
Actions permissions, secret scanning) are declared in
[curantes/.github](https://github.com/curantes/.github), together with
those of my other repos. Change them there, not in the web UI.

What it means here: changes to `main` only by PR with `flake-check` green
and up to date, signed commits, resolved review threads, squash merges
only (title = PR title, so it must be a Conventional Commit), and no
bypass. No auto-merge, so Renovate PRs are reviewed: nixos-unstable can
build fine and still change behaviour.
