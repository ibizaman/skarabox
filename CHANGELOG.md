<!---

Template:

## Breaking Changes

## New Features

## User Facing Backwards Compatible Changes

## Fixes

## Other Changes

-->

# Upcoming Release

## Fixes

- Only expose the `<host>-beacon` and `beacon-usbimager` packages on Linux, so that `nix flake check`
  evaluates on macOS.

# v1.7.0

## Breaking Changes

- Removed `x86_64-darwin` from supported systems.

## New Features

- Support bios bootloader.
- Handle using ssh agent to store private ssh key.
- Add options to override how to access the beacon. Mostly needed when using cloud services where
  Skarabox does not handle creating the beacon.

## User Facing Backwards Compatible Changes

- Deprecated `skarabox.sshAuthorizedKey` in favor of `skarabox.sshAuthorizedKeys`, which accepts a
  list of non-empty, single-line SSH public key strings or paths to files containing one such key.
  This change applies only to target hosts.
- Deprecated the beacon module's `skarabox.sshAuthorizedKey` option in favor of
  `skarabox.sshAuthorizedKeys`. The new option requires a list while preserving the beacon's
  existing handling of string and path entries.
- Switch to systemd initrd from scripted initrd.
- `known_hosts` file is now mutable. It makes for a much nicer user experience.

## Other Changes

- `<hostname>-unlock` now retries for 5 minutes until success instead of stopping after first
  failure.
- Add `nixfmt-tree` and format codebase.
- Print host key when starting beacon.
- Print ssh listening port when starting beacon.
- Accept host key on first connection to beacon.
- SSH public keys used for authorized keys entries are validated.
- Handle if nixos-facter is not installed on beacon. This happens mostly on cloud services where
  Skarabox did not create the beacon.

# v1.6.0

## Breaking Changes

- Added zfs dataset `safe/zpool-cache` on mountpoint `/etc/zfs` which stores the [ZFS cache file](https://nixos.org/manual/nixos/stable/#sec-zfs-state).
  Follow the PR for how to migrate https://github.com/ibizaman/skarabox/pull/232
- Added zfs dataset `safe/var-lib-systemd` on mountpoint `/var/lib/systemd` which stores the [state of systemd](https://nixos.org/manual/nixos/stable/#sec-var-systemd).
  Follow the PR for how to migrate https://github.com/ibizaman/skarabox/pull/240
- Added zfs dataset which stores the [state of journalctl](https://nixos.org/manual/nixos/stable/#sec-var-journal)
  Follow the PR for how to migrate https://github.com/ibizaman/skarabox/pull/241

## Fixes

- Mount `/persist` on early boot because it contains the key to decrypt other zpools like `data`. https://github.com/ibizaman/skarabox/pull/252
- Make `/etc/machine-id` declarative and persistent across reboots https://nixos.org/manual/nixos/stable/#sec-machine-id

## Other Changes

- Disabled `boot.initrd.systemd` for the moment.

## Breaking Changes

# v1.5.0

## Breaking Changes

- Added zfs dataset `safe/users` on mountpoint `/var/lib/nixos` which stores the [uid and gid mappings](https://nixos.org/manual/nixos/stable/#sec-state-users).
  Follow the PR for how to migrate https://github.com/ibizaman/skarabox/pull/223

# v1.4.0

## Breaking Changes

- Removed command-line argument `-n` to flake `#init` command.
  This command was to initialize with a custom hostname but it was not working
  so it was removed in the meantime.
- Removed flake `skarabox.sshAuthorizedKey` because it was a duplicate of the NixOS module one.

## New Features

- Allow to configure hotspot SSID with option `skarabox.hotspot.ssid` which defaults to `Skarabox`.
- Re-use configuration from host for beacon.
  This means the beacon uses the same DHCP or static network configuration than the final host.

## Fixes

- Fix network DHCP setup which was conflicting between systemd and the NixOS' custom script.

# v1.3.0

## Breaking Changes

- Do not allow to override lib in `nixosSystem` function.
  It was a bad idea.
  This was added to support SelfHostBlocks but now that project
  sets up a new `shb` variable containing its functions using `_module.args.shb`.
  The template is updated too.

  ```diff
    skarabox.hosts = {
      myskarabox = {
        nixpkgs = inputs.selfhostblocks.lib.${system}.patchedNixpkgs;
  -     pkgs = inputs.selfhostblocks.lib.${system}.pkgs;

        modules = [
  +       {
  +         nixpkgs.overlays = [
  +           selfhostblocks.overlays.${system}.default
  +         ];
  +       }
        ];
      };
    };
  ```

## Other Changes

- Some rewrite of the manual.

# v1.2.0

## New Features

- Allow to customize starting hostname instead of hardcoded `myskarabox`.

## Breaking Changes

- Remove `hostId` file and directly set the value in the host's `configuration.nix` file.
- Remove `ssh_port` and `ssh_boot_port` files and directly set the value in the host's `configuration.nix` file.
- Remove `ip` and `system` files and directly set the value in the host's `flake.nix` file.
- Added `skarabox.hosts.<name>.pkgs` option to allow overriding `pkgs.lib`.

  ```diff
    skarabox.hosts = {
      myskarabox = {
          nixpkgs = inputs.selfhostblocks.lib.${system}.patchedNixpkgs;
  +       pkgs = inputs.selfhostblocks.lib.${system}.pkgs;
      };
    };
  ```

- Removed `system` from `nixosModules` flake output.

  ```diff
  - inputs.selfhostblocks.nixosModules.${system}.default
  + inputs.selfhostblocks.nixosModules.default
  ```

## Fixes

- Fix multiple hosts overwriting each other in flake outputs.
- Beacon script can be run a darwin guests.

## Other Changes

- `known_hosts` file is generated also with the host's ip without the port.

# v1.1.0

## New Features

- Make `colmena` and `deploy-rs` optional.
- Add integration with SelfHostBlocks in flake template.
- Make `nixosSystem` function take patch to modules and lib too.
- Add preliminary support for darwin hosts. Fixed some binary commands incompatibilities.
  It works as long as you can cross-compile to the target system.
- Allow to pass most options requiring a file as the string value itself instead.

# v1.0.1

First release deemed good enough.
