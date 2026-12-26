{ config, lib, ... }:
let
  cfg = config.skarabox.disks;

  inherit (lib)
    mkIf
    mkOption
    optionals
    optionalString
    types
    ;
in
{
  options.skarabox.disks = {
    rootPool = mkOption {
      description = "ZFS root pool where the OS is stored.";
      type =
        with types;
        submodule {
          options = {
            name = mkOption {
              type = types.str;
              description = "Name of the root pool";
              default = "root";
            };

            disk1 = mkOption {
              type = types.str;
              description = "SSD disk on which to install. Required";
              example = "/dev/nvme0n1";
            };

            disk2 = mkOption {
              type = types.nullOr types.str;
              description = "Mirror SSD disk on which to install. Optional. Boot partition will be mirrored too.";
              example = "/dev/nvme0n2";
              default = null;
            };

            reservation = mkOption {
              type = types.str;
              description = ''
                Disk size to reserve for ZFS internals. Should be between 10% and 15% of available size as recorded by zpool.

                To get available size on zpool:

                   zfs get -Hpo value available <pool name>

                Then to set manually, if needed:

                   sudo zfs set reservation=100G <pool name>
              '';
              example = "100G";
            };

            bootloader = mkOption {
              type = types.enum [
                "uefi"
                "bios"
              ];
              description = ''
                What bootloader mode to use.
              '';
              default = if config.hardware.facter.detected.uefi.supported then "uefi" else "bios";
              defaultText = ''if config.hardware.facter.detected.uefi.supported then "uefi" else "bios"'';
              example = "bios";
            };
          };
        };
    };

    dataPool = mkOption {
      description = "ZFS pool to store important data.";
      type =
        with types;
        submodule {
          options = {
            enable = lib.mkEnableOption "the data pool on other hard drives." // {
              default = true;
            };

            name = mkOption {
              type = types.str;
              description = "Name of the data pool";
              default = "zdata";
            };

            disk1 = mkOption {
              type = types.str;
              description = "First disk on which to install the data pool.";
              example = "/dev/sda";
            };

            disk2 = mkOption {
              type = types.str;
              description = "Second disk on which to install the data pool.";
              example = "/dev/sdb";
            };

            reservation = mkOption {
              type = types.str;
              description = ''
                Disk size to reserve for ZFS internals. Should be between 5% and 10% of available size as recorded by zpool.

                To get available size on zpool:

                   zfs get -Hpo value available <pool name>

                Then to set manually, if needed:

                   sudo zfs set reservation=100G <pool name>
              '';
              example = "1T";
            };
          };
        };
    };

    initialBackupDataset = mkOption {
      type = types.bool;
      description = "Create the backup dataset.";
      default = true;
    };

  };

  config = {
    disko.devices = {
      disk =
        let
          hasRaid = cfg.rootPool.disk2 != null;

          mkRoot =
            {
              disk,
              id ? "",
            }:
            {
              type = "disk";
              device = disk;
              content = {
                type = "gpt";
                partitions = {
                  zfs = {
                    size = "100%";
                    content = {
                      type = "zfs";
                      pool = cfg.rootPool.name;
                    };
                  };
                  ESP = {
                    size = "500M";
                    type = "EF00";
                    content = {
                      type = "filesystem";
                      format = "vfat";
                      mountpoint = "/boot${id}";
                      # Otherwise you get https://discourse.nixos.org/t/security-warning-when-installing-nixos-23-11/37636/2
                      mountOptions = [ "umask=0077" ];
                      # Copy the host_key needed for initrd in a location accessible on boot.
                      # It's prefixed by /mnt because we're installing and everything is mounted under /mnt.
                      # We're using the same host key because, well, it's the same host!
                      postMountHook = ''
                        cp /tmp/host_key /mnt/boot${id}/host_key
                      '';
                    };
                  };
                }
                // lib.optionalAttrs (cfg.rootPool.bootloader == "bios") {
                  boot = {
                    size = "1M";
                    type = "EF02";
                    attributes = [ 0 ];
                  };
                };
              };
            };

          mkDataDisk = dataDisk: {
            type = "disk";
            device = dataDisk;
            content = {
              type = "gpt";
              partitions = {
                zfs = {
                  size = "100%";
                  content = {
                    type = "zfs";
                    pool = cfg.dataPool.name;
                  };
                };
              };
            };
          };
        in
        {
          root = mkRoot { disk = cfg.rootPool.disk1; };
          # Second root must have id=-backup.
          root1 = mkIf hasRaid (mkRoot {
            disk = cfg.rootPool.disk2;
            id = "-backup";
          });
          data1 = mkIf cfg.dataPool.enable (mkDataDisk cfg.dataPool.disk1);
          data2 = mkIf cfg.dataPool.enable (mkDataDisk cfg.dataPool.disk2);
        };
      zpool = {
        ${cfg.rootPool.name} = {
          type = "zpool";
          mode = if cfg.rootPool.disk2 != null then "mirror" else "";
          options = {
            ashift = "12";
            autotrim = "on";
          };
          rootFsOptions = {
            encryption = "on";
            keyformat = "passphrase";
            keylocation = "file:///tmp/root_passphrase";
            compression = "lz4";
            canmount = "off";
            xattr = "sa";
            atime = "off";
            acltype = "posixacl";
            recordsize = "1M";
            "com.sun:auto-snapshot" = "false";
          };
          # Need to use another variable name otherwise I get SC2030 and SC2031 errors.
          preCreateHook = ''
            pname=$name
            if [ ! -s /tmp/root_passphrase ]; then
              echo "Error: root passphrase file /tmp/root_passphrase is missing or empty. Check skarabox.hosts.<name>.secretsRootPassphrasePath and skarabox.hosts.<name>.secretsFilePath." >&2
              exit 1
            fi
            if ! grep -Eq '^.{8}' /tmp/root_passphrase; then
              echo "Error: root passphrase in /tmp/root_passphrase is too short (minimum 8 characters). Check skarabox.hosts.<name>.secretsRootPassphrasePath." >&2
              exit 1
            fi
          '';
          # Needed to get back a prompt on next boot.
          # See https://github.com/nix-community/nixos-anywhere/issues/161#issuecomment-1642158475
          postCreateHook = ''
            zfs set keylocation="prompt" $pname
          '';

          # Follows https://grahamc.com/blog/erase-your-darlings/
          datasets = {
            # TODO: compute percentage automatically in postCreateHook
            "reserved" = {
              options = {
                canmount = "off";
                mountpoint = "none";
                # TODO: compute this value using percentage
                reservation = cfg.rootPool.reservation;
              };
              type = "zfs_fs";
            };

            "local/root" = {
              type = "zfs_fs";
              mountpoint = "/";
              options.mountpoint = "legacy";
              postCreateHook = "zfs list -t snapshot -H -o name | grep -E '^${cfg.rootPool.name}/local/root@blank$' || zfs snapshot ${cfg.rootPool.name}/local/root@blank";
            };

            # https://nixos.org/manual/nixos/stable/#sec-state-nix
            "local/nix" = {
              type = "zfs_fs";
              mountpoint = "/nix";
              options.mountpoint = "legacy";
            };

            "safe/home" = {
              type = "zfs_fs";
              mountpoint = "/home";
              options.mountpoint = "legacy";
            };

            "safe/persist" = {
              type = "zfs_fs";
              mountpoint = "/persist";
              # It's prefixed by /mnt because we're installing and everything is mounted under /mnt.
              options.mountpoint = "legacy";
              postMountHook = optionalString cfg.dataPool.enable ''
                cp /tmp/data_passphrase /mnt/persist/data_passphrase
              '';
            };

            # https://nixos.org/manual/nixos/stable/#sec-state-users
            "safe/users" = {
              type = "zfs_fs";
              mountpoint = "/var/lib/nixos";
              options.mountpoint = "legacy";
            };

            # https://nixos.org/manual/nixos/stable/#sec-zfs-state
            "safe/zpool-cache" = {
              type = "zfs_fs";
              mountpoint = "/etc/zfs";
              options.mountpoint = "legacy";
            };

            # https://nixos.org/manual/nixos/stable/#sec-var-systemd
            "safe/var-lib-systemd" = {
              type = "zfs_fs";
              mountpoint = "/var/lib/systemd";
              options.mountpoint = "legacy";
            };

            # https://nixos.org/manual/nixos/stable/#sec-var-journal
            "safe/var-log-journal" = {
              type = "zfs_fs";
              mountpoint = "/var/log/journal";
              options.mountpoint = "legacy";
            };
          };
        };

        ${cfg.dataPool.name} = mkIf cfg.dataPool.enable {
          type = "zpool";
          mode = "mirror";
          options = {
            ashift = "12";
            autotrim = "on";
          };
          rootFsOptions = {
            encryption = "on";
            keyformat = "passphrase";
            keylocation = "file:///tmp/data_passphrase";
            compression = "lz4";
            canmount = "off";
            xattr = "sa";
            atime = "off";
            acltype = "posixacl";
            recordsize = "1M";
            "com.sun:auto-snapshot" = "false";
            mountpoint = "none";
          };
          # Need to use another variable name otherwise I get SC2030 and SC2031 errors.
          preCreateHook = ''
            pname=$name
            if [ ! -s /tmp/data_passphrase ]; then
              echo "Error: data passphrase file /tmp/data_passphrase is missing or empty. Check skarabox.hosts.<name>.secretsDataPassphrasePath and skarabox.hosts.<name>.secretsFilePath." >&2
              exit 1
            fi
            if ! grep -Eq '^.{8}' /tmp/data_passphrase; then
              echo "Error: data passphrase in /tmp/data_passphrase is too short (minimum 8 characters). Check skarabox.hosts.<name>.secretsDataPassphrasePath." >&2
              exit 1
            fi
          '';
          postCreateHook = ''
            zfs set keylocation="file:///persist/data_passphrase" $pname;
          '';
          datasets = {
            # TODO: create reserved dataset automatically in postCreateHook
            "reserved" = {
              options = {
                canmount = "off";
                mountpoint = "none";
                # TODO: compute this value using percentage
                reservation = cfg.dataPool.reservation;
              };
              type = "zfs_fs";
            };
          }
          // lib.optionalAttrs cfg.initialBackupDataset {
            "backup" = {
              type = "zfs_fs";
              mountpoint = "/srv/backup";
              options.mountpoint = "legacy";
            };
            # TODO: create datasets automatically upon service installation (e.g. Nextcloud, etc.)
            #"nextcloud" = {
            #  type = "zfs_fs";
            #  mountpoint = "/srv/nextcloud";
            #};
          };
        };
      };
    };
    fileSystems."/srv/backup" = mkIf (cfg.dataPool.enable && cfg.initialBackupDataset) {
      options = [ "nofail" ];
    };

    boot.supportedFilesystems = [ "zfs" ];
    boot.zfs.forceImportRoot = false;
    # To import the zpool automatically
    boot.zfs.extraPools = optionals cfg.dataPool.enable [ cfg.dataPool.name ];

    # This is needed to make the /boot*/host_key available early
    # enough to be able to decrypt the sops file on boot,
    # when the /etc/shadow file is first generated.
    # We assume mkRoot will always be called with at least id=1.
    fileSystems = {
      "/boot".neededForBoot = true;
      "/boot-backup" = mkIf (cfg.rootPool.disk2 != null) { neededForBoot = true; };
    };

    # This is needed so the keys to decrypt the data zpool
    # is available when the zpool is imported.
    fileSystems = {
      "/persist".neededForBoot = true;
    };

    # Follows https://grahamc.com/blog/erase-your-darlings/
    # https://github.com/NixOS/nixpkgs/pull/346247/files
    boot.initrd.systemd.services.skarabox-rollback-root = {
      description = "Rollback impermanent root dataset";
      # NixOS' ZFS module imports the root pool in this generated service.
      # The rollback can only run after the pool is available.
      after = [ "zfs-import-${cfg.rootPool.name}.service" ];
      before = [ "sysroot.mount" ];
      requiredBy = [ "sysroot.mount" ];
      # Match the generated ZFS import unit's early initrd ordering.
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        # Ordering:
        # 1. zfs-import-root.service waits for the encrypted pool to be unlocked.
        # 2. sysroot.mount requires this service, and Before=sysroot.mount orders
        #    the rollback after import but before /sysroot is mounted.
        # 3. /sysroot submounts are mounted.
        # 4. initrd-nixos-activation.service has RequiresMountsFor=/sysroot/run,
        #    so systemd later creates another transaction that ensures
        #    sysroot.mount and its requirements are available before activation.
        # A plain oneshot is inactive after ExecStart exits, so that later
        # transaction can run the rollback a second time after /sysroot submounts
        # already exist. Keep it active (exited) to record that rollback already
        # ran this boot.
        RemainAfterExit = true;
      };
      path = [ config.boot.zfs.package ];
      script = ''
        zfs rollback -r ${cfg.rootPool.name}/local/root@blank
      '';
    };

    # Setup Grub to support UEFI.
    # nodev is for UEFI.
    boot.loader.grub =
      let
        isUEFI = cfg.rootPool.bootloader == "uefi";
      in
      {
        enable = true;
        efiSupport = isUEFI;
        efiInstallAsRemovable = isUEFI;

        mirroredBoots = lib.mkForce (
          [
            {
              path = "/boot";
              devices = if isUEFI then [ "nodev" ] else [ cfg.rootPool.disk1 ];
            }
          ]
          ++ (optionals (cfg.rootPool.disk2 != null) [
            {
              path = "/boot-backup";
              devices = if isUEFI then [ "nodev" ] else [ cfg.rootPool.disk2 ];
            }
          ])
        );
      };

    services.zfs.autoScrub.enable = true;
  };
}
