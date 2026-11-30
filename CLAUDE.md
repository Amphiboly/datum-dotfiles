# System & Hardware Context

- OS: NixOS, unstable channel. Fully flake-based.
- Config: this repo (`~/Projects/datum/datum-config`). There is no
  `/etc/nixos/` — the directory does not exist, so anything that falls back to
  channels or `<nixos-config>` will fail.
- Host attribute: `datum` (`nixosConfigurations.datum`, defined in `flake.nix`).
- Hardware: HP Spectre x360 15-ch00x (since 2026-10-12), i7-8550U, NVIDIA
  MX150, 16 GB, 1 TB NVMe, TPM 2.0, Intel AX210 Wi-Fi/BT (since 2026-10-16,
  replacing the 9260; interface `wlp59s0`, no config needed). Disk layout is
  managed by disko: LUKS around btrfs, unlocked at boot by TPM2 + PIN (PCR 7,
  so it depends on Secure Boot), with the passphrase and a recovery key as
  fallbacks; all three are in 1Password. The initrd is systemd-based
  (nixpkgs' default; the repo doesn't set `boot.initrd.systemd.enable`), so
  systemd-cryptsetup does the unlock. Its crypttab options
  (`tpm2-device=auto`, `tries=0`) live in `hosts/datum/disko-config.nix`;
  `tries=0` matters, see the comment there. After a BIOS or dbx update the
  PIN may stop working: use the passphrase once, then re-enroll (command in
  the disko header).
- Impermanence (since 2026-11-11): the root subvolume `@` is wiped at
  every boot. An initrd unit moves it to `/mnt/btrfs-root/old_roots/`
  (kept 14 days) and creates an empty one. What survives is in
  `/persist` (`@persist`), bind-mounted or symlinked back into place by
  nix-community/preservation, configured in `modules/nixos/impermanence.nix`;
  that is the only module that knows about `/persist`. `/nix`, `/home`
  and `~/Dropbox` are separate subvolumes and untouched. So: state written
  anywhere else on `/` (a key from `ssh-keygen`, a file under `/var/lib`,
  root's dotfiles) is gone after the next reboot. Make it declarative, put
  secrets in sops, or add the path to `impermanence.nix`. A switch that
  adds a mount whose device or subvolume doesn't exist yet drops the
  running system into emergency mode; for anything like that, use
  `nh os boot .` and a reboot. History and rationale: `IMPERMANENCE-PLAN.md`.
- Boot: Secure Boot ON, via lanzaboote (`modules/nixos/secure-boot.nix`)
  with our own sbctl keys in `/var/lib/sbctl` plus Microsoft's. Lanzaboote
  replaces systemd-boot (`boot.loader.systemd-boot.enable` is mkForced
  off). The ESP holds signed stubs; the kernel itself shows as unsigned in
  `sbctl verify`, which is expected (the stubs check it by hash). The
  firmware is AMI Aptio with HP consumer menus: Secure Boot lives under
  System Configuration → Boot Options. Never "Clear All Secure Boot Keys"
  casually; it wipes dbx too. If it won't boot, turning Secure Boot off in
  the BIOS is the safe fallback.
- Desktop: Umbriel + Noctalia, the only session, behind noctalia-greeter
  (greetd; `modules/nixos/desktop/noctalia-greeter.nix`). COSMIC and
  cosmic-greeter were removed on 2026-11-03 (tag `last-cosmic` has the
  last config with them). Two PAM services front the screens:
  - The login screen is `greetd`. greetd runs the PAM conversation for
    noctalia-greeter, and its stack is just `substack login`. Face login
    is Enter on an empty field (the greeter's `allow_empty_password`).
  - Noctalia's lock screen is `login`, hardcoded in noctalia. Console
    logins use it too.

  Gaze is enabled on `login`, not on `greetd`, which gets it through the
  substack (facial-auth.nix).
- Authentication: GunduLabs Gaze (`gazed` daemon + `pam_gaze.so`), see
  `modules/nixos/facial-auth.nix`.

## Rebuilding

Use `nh` (what `deploy.sh` drives), from the repo root:

    nh os switch .

or plain nixos-rebuild with an explicit flake ref:

    sudo nixos-rebuild switch --flake .#datum

A bare `nixos-rebuild switch` does NOT work here — it drops to legacy channel
mode and dies looking for `<nixos-config>`.

## Cameras

- Built-in HP Wide Vision FHD (SunplusIT, `0408:5251`), RGB + IR, and it
  works. One USB device, two UVC functions: colour MJPEG up to 1080p
  (`/dev/video0`) and IR 352x352 GREY (`/dev/video2`). Gaze uses it for both
  spectra: IR pinned as `usb:0408:5251`, RGB as `/dev/video0`, because
  Gaze 0.3.9's `usb:` resolver skips MJPEG-only nodes (see facial-auth.nix).
- The IR emitter strobes on alternate frames by itself whenever the IR stream
  starts (Microsoft camera XU, unit 7, selector 6, already in mode 2), so Gaze
  needs no emitter profile and `emitter_enabled` stays off. Details and
  measurements are in `modules/nixos/facial-auth.nix`.

# Technical Constraints & Guidelines

- Gaze packaging: do NOT write a custom derivation or overlay for it. Upstream
  ships a flake with `packages.*` and a full `nixosModules.default` (systemd
  unit, D-Bus and polkit policy, PAM wiring). It is a flake input; configure it
  through `services.gaze.*`. Never `curl | sh`.
- `gaze doctor`: run it as rik from the graphical session, not with sudo.
  Under sudo its "Camera session" check looks for root's PipeWire session
  (`/run/user/0/pipewire-0`), finds none, and reports an error that means
  nothing. As rik it is clean (since 0.6.0: 0 errors; it also shows which
  node `usb:0408:5251` resolves to). Two lines are expected: the "State
  storage" warning (the TPM-sealed key has no PCR policy; `/var/lib/gaze`
  is on LUKS via `/persist`, which is the protection it asks for) and
  "Keyring: off" (an optional feature not in use). Before 0.6.0 it also
  falsely reported `pam_gaze.so is not installed` (it probed FHS paths);
  if that ever comes back, it is still false: NixOS references PAM
  modules by store path. Do not "reinstall the base package".
- PAM: keep the password a working fallback in every stack. The gaze rule goes
  in as `sufficient` ahead of `pam_unix`. Do not assign literal `order` numbers
  — offset from a neighbouring rule, since nixpkgs renumbers between releases.
- Model files: Gaze downloads its ML models (SCRFD, ArcFace, MiniFASNet-V2) on
  first use. The daemon runs with `ProtectSystem=strict`, so cache must stay
  under `/var/cache/gaze`.
- 1Password: installed via `programs._1password{,-gui}`, not `home.packages` —
  the GUI needs a setuid browser-support helper and a polkit policy. It also
  owns the SSH agent; `services.gnome.gcr-ssh-agent` is deliberately disabled.
  The agent only listens while the app is running, hence the autostart entry.

# Architecture

- Target: modular dendritic structure, one app/tool per file. System modules in
  `modules/nixos/`, Home Manager modules in `home/modules/`, per-host
  composition in `hosts/<host>/`.
- Multi-user: keep system-level privileges separate from user-level Home
  Manager ones. Users must be able to change their own config without full
  system rebuild access — see the standalone `homeConfigurations` in
  `flake.nix`, which apply without sudo. Passwords are the exception:
  `users.mutableUsers = false` (since 2026-11-09), so they are
  admin-managed sops hashes; see `modules/nixos/users/default.nix`.
- Decoupling: Home Manager modules should remain extractable and usable
  independently of `nixosConfigurations`.

# Architectural Rules

- Avoid multi-file global rewrites in a single command.
- Validate incrementally with `nix eval` or `nix flake check` before rebuilding.
- Statix and deadnix are installed and should be used. For shell scripts
  (`deploy.sh` and the like), so is shellcheck.
  - Known, accepted statix warning: W20 (repeated `systemd` key) in
    `modules/nixos/backups.nix`. Ignore it. The separate `systemd.*`
    assignments are intentional (each unit sits with its section), and the
    reason is commented at the first one. Don't merge them to silence statix.
- Use the `mcp-nixos` tool to query accurate package names, options, and Home Manager attributes before suggesting changes.
