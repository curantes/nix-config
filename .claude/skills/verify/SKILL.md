---
name: verify
description: Check that a change in this repository does what it should on the live machine, by previewing what a home-manager switch would change and checking the result after it. Use after changing a module, host, package or flake.lock here, before saying it works or asking the user to switch, and when the user asks what a switch would change.
---

`nix flake check` shows that a change builds. This shows what it does to the
machine. It adds to the check; it doesn't replace it.

## Before the switch

1. Say in one sentence what should be different afterwards, and what
   shouldn't.
2. `git add` new files, then build without switching, as a standalone
   command:

   ```
   nix build --no-link --print-out-paths .#homeConfigurations.curantes.activationPackage
   ```

3. `bash .claude/skills/verify/preview.sh PATH`, with the printed store path.
   It compares with the live generation. Read the whole output:

   - **Files, activation script, commands**: every difference must follow
     from the change. New directories are only named: read them in PATH.
   - **Files in the way**: the switch stops on these, unless the module sets
     `force`. The user decides what happens to them: don't delete any.
   - **Packages**: new, gone or another version, fonts included.
   - **Rebuilt**: programs and scripts that changed under the same name. For
     one of ours (`claude-*`, `host-check`, `sbx-nightly`), the source diff
     says what changed. `home-manager-generation` and `home-manager-path`
     change almost every time.
   - **Merge into ...**: the live settings before and after. A `-` line can
     be something the user set by hand that the switch would undo: point it
     out. "Stays set" means that dropping the key has no effect: declare its
     off value instead.

4. If there are differences the change doesn't explain, the live generation
   may not be from `main`. Build that too and pass it as the second argument:

   ```
   nix build --no-link --print-out-paths "git+file:///home/curantes/.config/home-manager?ref=main#homeConfigurations.curantes.activationPackage"
   ```

5. Where possible, try the changed thing from PATH: run the program from
   `PATH/home-path/bin`, or let it parse its new config. Never run
   `PATH/activate`: that is the switch.

"Nothing would change" for a change that should do something means it isn't
imported, enabled or tracked by git. The exception is `programs/nvim`: it is
linked from this checkout, so edits are live without a switch. For a change to the shared modules that
purple doesn't use, say that only the build was checked.

## After the switch

The user runs `! nh home switch`. Then run `preview.sh PATH` again: it must
say "Same generation". Check the live result where the sandbox can see it,
and ask the user to run the rest in a terminal, only what the change needs:

| Changed | Command |
| --- | --- |
| Claude Code settings, hooks or skills | `claude-selftest --host-only`; new hooks and settings may need a new session |
| Sandbox settings | `claude-selftest` (about a cent of Haiku) |
| systemd units | `systemctl --user status UNIT` |
| Nix, services or `host-check` | `host-check` |
| Shell, prompt, terminal or desktop | Open a new one and say what to look for |

## Report

What the switch changes, anything unexpected, and what was seen working as
opposed to only built. Name what couldn't be checked.
