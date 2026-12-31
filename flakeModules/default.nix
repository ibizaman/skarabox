{
  config,
  lib,
  inputs,
  ...
}:
let
  topLevelConfig = config;
  cfg = config.skarabox;

  inherit (lib)
    concatMapAttrs
    concatStringsSep
    mapAttrs
    mapAttrsToList
    mkOption
    optionalAttrs
    types
    ;

  readAndTrim = f: lib.strings.trim (builtins.readFile f);
  readAsStr = v: if lib.isPath v then readAndTrim v else v;

  beacon-module =
    hostCfg:
    {
      config,
      lib,
      modulesPath,
      ...
    }:
    {
      imports = [
        ../modules/beacon.nix
        (modulesPath + "/profiles/minimal.nix")
        {
          skarabox.hostname = "${hostCfg.skarabox.hostname}-beacon";
          skarabox.staticNetwork = hostCfg.skarabox.staticNetwork;
          skarabox.username = hostCfg.skarabox.username;
          skarabox.sshAuthorizedKeys = hostCfg.skarabox.sshAuthorizedKeys;
          skarabox.sshPort = hostCfg.skarabox.sshPort;
          skarabox.hotspot.ip = lib.mkIf (
            hostCfg.skarabox.staticNetwork != null
          ) hostCfg.skarabox.staticNetwork.ip;
        }
      ];
    };

  skaraboxLib = import ../lib/functions.nix { inherit (inputs) nixpkgs; };
in
{
  options.skarabox = {
    sopsKeyPath = mkOption {
      description = "Path from the top of the repo to the main sops key.";
      # Using string here so the sops key does not end up in the nix store.
      type = types.str;
      default = "sops.key";
    };

    hosts = mkOption {
      description = "Hosts managed by Skarabox.";
      default = { };
      type = types.attrsOf (
        types.submodule (
          { name, config, ... }:
          {
            options =
              let
                hostCfg = topLevelConfig.flake.nixosConfigurations.${name}.config;
              in
              {
                nixpkgs = mkOption {
                  # No evaluation or merging is wanted here, thus the raw type.
                  type = types.raw;
                  defaultText = "inputs.nixpkgs";
                  default = null;
                  description = ''
                    If given, overrides nixpkgs in the nixosConfiguration, including `nixos/modules/`.

                    By default, uses the nixpkgs input.

                    This option allows to patch nixpkgs following https://wiki.nixos.org/wiki/Nixpkgs/Patching_Nixpkgs
                  '';
                };
                specialArgs = mkOption {
                  description = "Extra specialArgs passed to the host nixosConfiguration.";
                  type = types.attrsOf types.raw;
                  default = { };
                };
                hostKeyPath = mkOption {
                  description = "Path from the top of the repo to the ssh private file used as the host key.";
                  type = types.str;
                  default = "${name}/host_key";
                };
                hostKeyPub = mkOption {
                  description = "SSH public file used as the host key.";
                  type =
                    with types;
                    oneOf [
                      str
                      path
                    ];
                  apply = readAsStr;
                  example = lib.literalExpression "./${name}/host_key.pub";
                };
                ip = mkOption {
                  description = ''
                    IP or hostname used to ssh into the server.

                    This can be the fqdn used to access the server
                    or the external IP if port forwarding is configured on the router
                    or the internal IP if on the same network.

                    All cases are valid and might need to be adapted if the server moves
                    or if the DNS or DHCP server are mis-configured.
                  '';
                  type = types.str;
                  default = "127.0.0.1";
                };
                sshPort = mkOption {
                  description = ''
                    Port used to ssh into the server.

                    By default it is the same as the port configured in the NixOS module in configuration.nix
                    but can be different if accessing the server from outside with some port forwarding enabled
                    or if you want to update the ssh port.

                    To update the ssh port of a live target host, first update the ssh port in the configuration.nix
                    then deploy the new change, and finally update the port here.
                  '';
                  type = types.port;
                  default = hostCfg.skarabox.sshPort;
                  defaultText = "topLevelConfig.flake.nixosConfigurations.${name}.config.skarabox.sshPort";
                };
                sshBootPort = mkOption {
                  description = ''
                    Port used to ssh into the server.

                    By default it is the same as the port configured in the NixOS module in configuration.nix
                    but can be different if accessing the server from outside with some port forwarding enabled
                    or if you want to update the ssh port.

                    To update the ssh port of a live target host, first update the ssh port in the configuration.nix
                    then deploy the new change, and finally update the port here.
                  '';
                  type = types.port;
                  default = hostCfg.skarabox.boot.sshPort;
                  defaultText = "topLevelConfig.flake.nixosConfigurations.${name}.config.skarabox.boot.sshPort";
                };
                sshPrivateKeyPath = mkOption {
                  description = "Path from the top of the repo to the ssh private file used to ssh into the host. Set to null if you use an ssh agent.";
                  type = types.nullOr types.str;
                  default = "${name}/ssh";
                };
                sshPublicKeyPath = lib.mkOption {
                  description = ''
                    Path from the top of the repo to the ssh public file used to ssh into the host.

                    Should be only necessary when using an ssh agent which has a lot of ssh keys.
                    Setting this option allows the ssh agent to know which key to give,
                    otherwise ssh might fail with "too many authentication attempts".

                    If set, you should probably set sshPrivateKeyPath to null.
                  '';
                  type = types.nullOr types.str;
                  default = null;
                };
                secretsFilePath = mkOption {
                  description = ''
                    Path from the top of the repo to the SOPS secrets file.

                    By default Skarabox assumes one secret file per host to avoid
                    sharing secrets across them but having only one file by specifying
                    "./secrets.yaml" is possible too.
                  '';
                  type = types.str;
                  default = "${name}/secrets.yaml";
                };
                secretsRootPassphrasePath = mkOption {
                  description = "Path in python dictionary format to the passphrase of the root ZFS pool as it is stored in the SOPS secrets file.";
                  type = types.str;
                  default = "['${name}']['disks']['rootPassphrase']";
                };
                secretsDataPassphrasePath = mkOption {
                  description = "Path in python dictionary format to the passphrase of the data ZFS pool as it is stored in the SOPS secrets file.";
                  type = types.str;
                  default = "['${name}']['disks']['dataPassphrase']";
                };
                extraSecretsPassphrasesPath = mkOption {
                  description = "Paths in python dictionary format to other passphrases for extra ZFS pools as they is stored in the SOPS secrets file.";
                  type = with types; attrsOf str;
                  default = { };
                  example = lib.literalExpression ''
                    {
                      backup_passphrase = "['${name}']['disks']['backupPassphrase']";
                    }
                  '';
                };
                knownHostsPath = mkOption {
                  description = "Path from the top of the repo to known hosts file.";
                  type = types.str;
                  default = "${name}/known_hosts";
                };
                system = mkOption {
                  description = ''
                    System of the host.

                    Can be the systm directly or a file containing the value.
                  '';
                  type =
                    with types;
                    oneOf [
                      str
                      path
                    ];
                  apply = readAsStr;
                };

                beacon = {
                  username = lib.mkOption {
                    description = ''
                      Username with which you can log into the beacon.

                      Defaults to the username configured for the target host, which should work in most cases.

                      If installing on a cloud instance, set this to the user that can ssh into the instance as given by your cloud provider.
                    '';
                    type = types.str;
                    default = hostCfg.skarabox.username;
                    defaultText = "topLevelConfig.flake.nixosConfigurations.${name}.config.skarabox.username";
                  };

                  sshPort = lib.mkOption {
                    type = types.int;
                    description = ''
                      Port the SSH daemon listens to on the beacon.

                      Defaults to the same port configured for the target host, which should work in most cases.

                      If installing on a cloud instance, set this to the port that can ssh into the instance as given by your cloud provider, usually 22.
                    '';
                    default = config.sshPort;
                    defaultText = "config.skarabox.sshPort";
                  };

                  sshPrivateKeyPath = lib.mkOption {
                    description = ''
                      Path from the top of the repo to the ssh private file used to ssh into the host.

                      Defaults to the ssh key for the target host `skarabox.hosts.<name>.sshPublicKeyPath`.

                      Set to null if you use an ssh agent. See also sshPublicKeyPath.
                    '';
                    type = types.nullOr types.str;
                    default = config.sshPrivateKeyPath;
                  };
                  sshPublicKeyPath = lib.mkOption {
                    description = ''
                      Path from the top of the repo to the ssh public file used to ssh into the host.

                      Defaults to the ssh key for the target host `skarabox.hosts.<name>.sshPublicKeyPath`.

                      Should be only necessary when using an ssh agent which has a lot of ssh keys.
                      Setting this option allows the ssh agent to know which key to give,
                      otherwise ssh might fail with "too many authentication attempts".

                      If set, you should probably set sshPrivateKeyPath to null.
                    '';
                    type = types.nullOr types.str;
                    default = config.sshPublicKeyPath;
                  };
                };

                modules = mkOption {
                  description = "Modules to add to the host nixosConfiguration. Add here all your own configuration.";
                  type = types.listOf types.anything;
                  default = [ ];
                };
                extraBeaconModules = mkOption {
                  description = "Modules to add to the beacon configuration. Use this to add static network config, for example.";
                  type = types.listOf types.anything;
                  default = [ ];
                  example = ''
                    extraBeaconModules = [
                      {
                        environment.systemPackages = [ pkgs.tmux ];
                      }
                    ];
                  '';
                };
              };
          }
        )
      );
    };
  };

  config = {
    perSystem =
      {
        self',
        inputs',
        config,
        pkgs,
        system,
        ...
      }:
      let
        sops = pkgs.writeShellApplication {
          name = "sops";

          runtimeInputs = [
            pkgs.sops
          ];

          text = ''
            SOPS_AGE_KEY_FILE=${cfg.sopsKeyPath} sops "$@"
          '';
        };

        decryptSecret = import ../lib/decrypt-secret.nix {
          inherit pkgs sops;
        };

        mkHostPackages =
          name: cfg':
          let
            hostCfg = topLevelConfig.flake.nixosConfigurations.${name}.config;

            # nix run .#boot-ssh
            boot-ssh = pkgs.writeShellApplication {
              name = "boot-ssh";

              runtimeInputs = [
                (import ../lib/ssh.nix {
                  inherit pkgs;
                })
              ];

              text = ''
                ssh \
                  "${cfg'.ip}" \
                  "${toString cfg'.sshBootPort}" \
                  root \
                  -o UserKnownHostsFile=${cfg'.knownHostsPath} \
                  -o ConnectTimeout=10 \
                  ${if cfg'.sshPrivateKeyPath != null then "-i ${cfg'.sshPrivateKeyPath}" else ""} \
                  ${if cfg'.sshPublicKeyPath != null then "-i ${cfg'.sshPublicKeyPath}" else ""} \
                  "$*"
              '';
            };

            # Create an ISO file with the beacon.
            #
            # This ISO file will need to be burned on a USB stick.
            # This can be done for example with usbimager that's
            # included in the template.
            beacon = inputs.nixos-generators.nixosGenerate {
              inherit system;
              format = "install-iso";

              modules = cfg'.extraBeaconModules ++ [
                (beacon-module hostCfg)
              ];
            };

            # Create and Start a VM that boots the ISO file with the beacon.
            #
            # Useful for testing a full installation.
            # This VM comes with 3 disks, one under /dev/nvme0n1
            # and the two other under /dev/sda and /dev/sdb. This
            # setup imitates a real server with one SSD disk for
            # the OS and two HDDs in mirror for the data.
            #
            #   nix run .#beacon-vm [<host-port> [<host-boot-port>]]
            #
            #   host-port:        Host part of the port forwarding for the SSH server
            #                     when the VM is booted.
            #                     (default: 2222)
            #   host-boot-port:   Host port of the port forwarding for the SSH server
            #                     used to decrypt the root partition upon booting
            #                     or rebooting after the installation process is done.
            #                     (default: 2223)
            #
            beacon-vm =
              let
                # About bootindex. On first boot, the nvme* drives cannot boot
                # so we will instead boot on the cdrom. After a successful installation,
                # we will be able to boot on the nvme* drives instead.
                script =
                  targetSystem:
                  (
                    let
                      targetPkgs = import inputs.nixpkgs { system = targetSystem; };

                      iso = inputs.nixos-generators.nixosGenerate {
                        system = targetSystem;
                        format = "install-iso";

                        modules = [
                          (beacon-module hostCfg)
                          (
                            { lib, modulesPath, ... }:
                            {
                              imports = [
                                # This profile adds virtio drivers needed in the guest
                                # to be able to share the /nix/store folder.
                                (modulesPath + "/profiles/qemu-guest.nix")
                              ];
                              # Since this is the VM and we will mount the hosts' nix store,
                              # we do not need to create a squashfs file.
                              config.isoImage.storeContents = lib.mkForce [ ];

                              # Share the host's nix store instead of the one created for the ISO.
                              # config.lib.isoFileSystems is defined in nixos/modules/installer/cd-dvd/iso-image.nix
                              config.lib.isoFileSystems = {
                                "/nix/.ro-store" = lib.mkForce {
                                  device = "nix-store";
                                  fsType = "9p";
                                  neededForBoot = true;
                                  options = [
                                    "trans=virtio"
                                    "version=9p2000.L"
                                    "msize=16384"
                                    "x-systemd.requires=modprobe@9pnet_virtio.service"
                                    "cache=loose"
                                  ];
                                };
                              };

                              config.boot.kernelParams = [
                                "console=tty0"
                                "console=ttyS0,115200"
                              ];
                            }
                          )
                        ];
                      };
                      nixos-qemu = targetPkgs.callPackage "${pkgs.path}/nixos/lib/qemu-common.nix" { };
                      qemu = nixos-qemu.qemuBinary pkgs.qemu;
                    in
                    pkgs.writeShellScriptBin "beacon-vm" ''
                      diskRoot1=.skarabox-tmp/diskRoot1.qcow2
                      diskRoot2=.skarabox-tmp/diskRoot2.qcow2
                      diskData1=.skarabox-tmp/diskData1.qcow2
                      diskData2=.skarabox-tmp/diskData2.qcow2

                      mkdir -p .skarabox-tmp
                      for d in $diskRoot1 $diskRoot2 $diskData1 $diskData2; do
                        [ ! -f $d ] && ${pkgs.qemu}/bin/qemu-img create -f qcow2 $d 20G
                      done

                      set -x

                      guestport=${toString hostCfg.skarabox.sshPort}
                      hostport=${toString cfg'.beacon.sshPort}
                      guestbootport=${toString hostCfg.skarabox.boot.sshPort}
                      hostbootport=${toString cfg'.sshBootPort}

                      ${qemu} \
                        -m 2048M \
                        -device virtio-rng-pci \
                        -net nic -net user,hostfwd=tcp::''${hostport}-:''${guestport},hostfwd=tcp::''${hostbootport}-:''${guestbootport} \
                        --virtfs local,path=/nix/store,security_model=none,mount_tag=nix-store \
                        --drive if=pflash,format=raw,unit=0,readonly=on,file=${targetPkgs.OVMF.firmware} \
                        --drive media=cdrom,format=raw,readonly=on,file=${iso}/iso/beacon.iso \
                        --drive format=qcow2,file=$diskRoot1,if=none,id=diskRoot1 \
                        --device nvme,drive=diskRoot1,serial=nvme0,bootindex=1 \
                        --drive format=qcow2,file=$diskRoot2,if=none,id=diskRoot2 \
                        --device nvme,drive=diskRoot2,serial=nvme1,bootindex=2 \
                        --drive id=diskData1,format=qcow2,if=none,file=$diskData1 \
                        --device ide-hd,drive=diskData1,serial=sda \
                        --drive id=diskData2,format=qcow2,if=none,file=$diskData2 \
                        --device ide-hd,drive=diskData2,serial=sdb \
                        $@
                    ''
                  );
              in
              script (
                if system == "x86_64-darwin" then
                  "x86_64-linux"
                else if system == "aarch64-darwin" then
                  "aarch64-linux"
                else
                  system
              );

            # Generate knownhosts file.
            #
            # gen-knownhosts-file <pub_key> <ip> <port> [<port>...]
            #
            # One line will be generated per port given.
            gen-knownhosts-file = pkgs.writeShellApplication {
              name = "gen-knownhosts-file";

              runtimeInputs = [
                (import ../lib/gen-knownhosts-file.nix {
                  inherit pkgs;
                })
              ];

              text = ''
                ip=${cfg'.ip}
                ssh_port=${toString cfg'.sshPort}
                ssh_boot_port=${toString cfg'.sshBootPort}
                host_key_pub="${cfg'.hostKeyPub}"

                gen-knownhosts-file \
                  "$host_key_pub" "$ip" $ssh_port $ssh_boot_port \
                  >> ${cfg'.knownHostsPath}
              '';
            };

            # Install a nixosConfigurations instance (<flake>) on a server.
            #
            # This command is intended to be run against a server which
            # was booted on the beacon. Although, the server could be booted
            # on any OS supported by nixos-anywhere. The latter has not been
            # tested in the context of Skarabox.
            #
            #   nix run .#install-on-beacon [<command> ...]
            #   nix run .#install-on-beacon
            #   nix run .#install-on-beacon -v
            install-on-beacon = pkgs.writeShellApplication {
              name = "install-on-beacon";
              runtimeInputs = [
                (import ../lib/install-on-beacon.nix {
                  inherit pkgs;
                  inherit (inputs.nixos-anywhere.packages.${system}) nixos-anywhere;
                })
                decryptSecret
                sops
              ];
              text =
                let
                  secrets = {
                    "root_passphrase" = {
                      path = cfg'.secretsRootPassphrasePath;
                      option = "secretsRootPassphrasePath";
                    };
                  }
                  // (optionalAttrs hostCfg.skarabox.disks.dataPool.enable {
                    "data_passphrase" = {
                      path = cfg'.secretsDataPassphrasePath;
                      option = "secretsDataPassphrasePath";
                    };
                  })
                  // (mapAttrs (secretName: path: {
                    inherit path;
                    option = "extraSecretsPassphrasesPath.${secretName}";
                  }) cfg'.extraSecretsPassphrasesPath);

                  secretValues = mapAttrsToList (secretName: secret: ''
                    secret_value_${secretName}="$(${lib.getExe decryptSecret} "${cfg'.secretsFilePath}" "${secret.path}" "${name}" "${secret.option}")"
                  '') secrets;

                  diskEncryptionTmpFiles = mapAttrsToList (secretName: secret: ''
                    echo "Using secret at ${secret.path} in file ${cfg'.secretsFilePath} for ${secretName}"
                    secret_file_${secretName}="$(mktemp -u)"
                    mkfifo -m 600 "$secret_file_${secretName}"
                    trap 'rm -f "$secret_file_${secretName}"' EXIT
                    # Write secret to FIFO in background - it will block until read
                    printf '%s' "$secret_value_${secretName}" > "$secret_file_${secretName}" &
                  '') secrets;
                in
                ''
                  ip=${toString cfg'.ip}
                  ssh_port=${toString cfg'.beacon.sshPort}
                  flake=".#${toString name}"

                  export SOPS_AGE_KEY_FILE="${cfg.sopsKeyPath}"

                ''
                + concatStringsSep "\n" secretValues
                + "\n"
                + concatStringsSep "\n" diskEncryptionTmpFiles
                + (
                  let
                    # Build the extra arguments list properly
                    extraArgs =
                      [ ]
                      ++ [
                        "--ssh-option"
                        "ConnectTimeout=10"
                      ]
                      ++ (lib.optionals (cfg'.beacon.sshPrivateKeyPath != null) [
                        "-i"
                        cfg'.beacon.sshPrivateKeyPath
                      ])
                      ++ (lib.optionals (cfg'.beacon.sshPublicKeyPath != null) [
                        "--ssh-public-key"
                        cfg'.beacon.sshPublicKeyPath
                      ])
                      ++ [
                        "--disk-encryption-keys"
                        "/tmp/host_key"
                        cfg'.hostKeyPath
                      ]
                      ++ (lib.flatten (
                        mapAttrsToList (secretName: _: [
                          "--disk-encryption-keys"
                          "/tmp/${secretName}"
                          "\$secret_file_${secretName}"
                        ]) secrets
                      ));

                    # Convert to a bash array declaration
                    argsString = concatStringsSep " " (map (arg: ''"${arg}"'') extraArgs);
                  in
                  ''

                    install-on-beacon \
                      -i "$ip" \
                      -u ${cfg'.beacon.username} \
                      -p "$ssh_port" \
                      -f "$flake" \
                      -- \
                      ${argsString} \
                      "$@"
                  ''
                );
            };

            # nix run .#ssh [<command> ...]
            # nix run .#ssh
            # nix run .#ssh echo hello
            #
            # Note: the private SSH key is not read into the nix store on purpose.
            ssh = pkgs.writeShellApplication {
              name = "ssh";

              runtimeInputs = [
                (import ../lib/ssh.nix {
                  inherit pkgs;
                })
              ];

              text = ''
                ssh \
                  "${cfg'.ip}" \
                  "${toString cfg'.sshPort}" \
                  ${hostCfg.skarabox.username} \
                  -o UserKnownHostsFile=${cfg'.knownHostsPath} \
                  -o ConnectTimeout=10 \
                  ${if cfg'.sshPrivateKeyPath != null then "-i ${cfg'.sshPrivateKeyPath}" else ""} \
                  ${if cfg'.sshPublicKeyPath != null then "-i ${cfg'.sshPublicKeyPath}" else ""} \
                  "$@"
              '';
            };

            ssh-beacon = pkgs.writeShellApplication {
              name = "ssh";

              runtimeInputs = [
                (import ../lib/ssh.nix {
                  inherit pkgs;
                })
              ];

              text = ''
                ssh \
                  "${cfg'.ip}" \
                  "${toString cfg'.beacon.sshPort}" \
                  ${cfg'.beacon.username} \
                  -o ConnectTimeout=10 \
                  -o StrictHostKeyChecking=accept-new \
                  -o UserKnownHostsFile=/dev/null \
                  ${if cfg'.beacon.sshPrivateKeyPath != null then "-i ${cfg'.beacon.sshPrivateKeyPath}" else ""} \
                  ${if cfg'.beacon.sshPublicKeyPath != null then "-i ${cfg'.beacon.sshPublicKeyPath}" else ""} \
                  "$@"
              '';
            };

            get-facter = import ../lib/get-facter.nix {
              inherit name pkgs ssh-beacon;
            };

            unlock = pkgs.writeShellApplication {
              name = "unlock";

              runtimeInputs = [
                pkgs.coreutils
                decryptSecret
                sops
                boot-ssh
              ];

              # skarabox-unlock-root answers systemd's ask-password request directly,
              # so this path must not allocate a TTY that could echo the passphrase.
              text = ''
                root_passphrase="$(${lib.getExe decryptSecret} "${cfg'.secretsFilePath}" "${cfg'.secretsRootPassphrasePath}" "${name}" "secretsRootPassphrasePath")"
                timeout=300
                started_at=$SECONDS
                deadline=$((started_at + timeout))

                # QEMU can accept a forwarded TCP connection before initrd SSH sends
                # its banner, which ConnectionAttempts alone does not retry.
                while ! printf '%s\n' "$root_passphrase" | boot-ssh -T -o ConnectionAttempts=10 "$@"; do
                  if ((SECONDS >= deadline)); then
                    printf 'Timed out waiting for initrd SSH.\n' >&2
                    exit 1
                  fi

                  printf 'Initrd SSH is not ready; retrying (%d/%d seconds elapsed).\n' "$((SECONDS - started_at))" "$timeout" >&2
                  sleep 1
                done
              '';
            };
          in
          {
            "${name}-boot-ssh" = boot-ssh;
            "${name}-sops" = sops;
            "${name}-beacon-vm" = beacon-vm;
            "${name}-ssh-beacon" = ssh-beacon;
            "${name}-gen-knownhosts-file" = gen-knownhosts-file;
            "${name}-install-on-beacon" = install-on-beacon;
            "${name}-ssh" = ssh;
            "${name}-get-facter" = get-facter;
            "${name}-unlock" = unlock;
          }
          // optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            "${name}-beacon" = beacon;
          };
      in
      {
        packages = {
          inherit sops;
          inherit (pkgs) age;
          inherit (inputs'.skarabox.packages)
            gen-hostId
            gen-new-host
            manualHtml
            add-sops-cfg
            sops-add-main-key
            sops-create-main-key
            ;
        }
        // (concatMapAttrs mkHostPackages cfg.hosts)
        // optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          beacon-usbimager = pkgs.usbimager;
        };
      };

    flake =
      flakeInputs:
      let
        # First, build all nixosConfigurations
        allNixosConfigurations = concatMapAttrs (
          name: cfg':
          let
            nixpkgs' = if cfg'.nixpkgs != null then cfg'.nixpkgs else inputs.nixpkgs;
            pkgs' = import nixpkgs' {
              inherit (cfg') system;
            };
          in
          {
            ${name} = skaraboxLib.nixosSystem {
              inherit nixpkgs';
              inherit (pkgs') lib;

              inherit (cfg') system specialArgs;
              modules = cfg'.modules ++ [
                inputs.skarabox.nixosModules.skarabox
                {
                  nixpkgs.hostPlatform = cfg'.system;
                }
              ];
            };
          }
        ) cfg.hosts;

        # Build packages lazily by grouping hosts by system, then creating packages per host.
        # Using groupBy + mapAttrs + listToAttrs maintains laziness: only accessed packages
        # trigger evaluation of their host. Each host's packages reference nixosConfigurations
        # directly, so they remain lazy thunks until accessed.
        hostsBySystem = lib.groupBy (name: cfg.hosts.${name}.system) (lib.attrNames cfg.hosts);

        allPackages = lib.mapAttrs (
          system: hostNames:
          lib.listToAttrs (
            lib.concatMap (name: [
              {
                name = name;
                value = allNixosConfigurations.${name}.config.system.build.toplevel;
              }
              {
                name = "${name}-debug-facter-nvd";
                value = allNixosConfigurations.${name}.config.hardware.facter.debug.nvd;
              }
              {
                name = "${name}-debug-facter-nix-diff";
                value = allNixosConfigurations.${name}.config.hardware.facter.debug.nix-diff;
              }
            ]) hostNames
          )
        ) hostsBySystem;

      in
      {
        nixosModules.beacon = beacon-module;
        nixosConfigurations = allNixosConfigurations;
        packages = allPackages;
      };
  };
}
