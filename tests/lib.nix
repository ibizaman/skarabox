{
  pkgs,
  ...
}:
let
  add-sops-cfg = pkgs.callPackage ../lib/add-sops-cfg.nix { };
  decryptSecret = import ../lib/decrypt-secret.nix {
    inherit pkgs;
    sops = pkgs.sops;
  };
  singleKeyFile = ./fixtures/single-ssh-key.pub;
  singleKey = pkgs.lib.removeSuffix "\n" (builtins.readFile singleKeyFile);
  multiKeyFile = ./fixtures/two-ssh-keys.pub;
  evalSshAuthorizedKey =
    sshAuthorizedKeys:
    (pkgs.lib.evalModules {
      modules = [
        (pkgs.path + "/nixos/modules/misc/assertions.nix")
        ../modules/options.nix
        (
          { ... }:
          {
            config.skarabox.sshAuthorizedKeys = sshAuthorizedKeys;
          }
        )
      ];
    }).config.skarabox.sshAuthorizedKeys;
  tryEvalSshAuthorizedKey =
    sshAuthorizedKeys:
    let
      value = evalSshAuthorizedKey sshAuthorizedKeys;
    in
    builtins.tryEval (builtins.deepSeq value value);

  exec =
    {
      name,
      cmd,
      init ? "",
    }:
    builtins.readFile (
      (pkgs.callPackage (
        { runCommand }:
        runCommand name
          {
            nativeBuildInputs = [
              add-sops-cfg
            ];
          }
          (
            let
              initFile = pkgs.writeText "init-sops" init;
            in
            ''
              mkdir $out
              ${if init != "" then "cat ${initFile} > $out/.sops.yaml" else ""}
              add-sops-cfg -o $out/.sops.yaml ${cmd}
            ''
          )
      ) { })
      + "/.sops.yaml"
    );

  decryptSecretCases =
    pkgs.runCommand "test-decrypt-secret"
      {
        nativeBuildInputs = [
          pkgs.age
          pkgs.sops
          pkgs.coreutils
          pkgs.gnugrep
          decryptSecret
        ];
      }
      ''
        set -eu
        export HOME="$TMPDIR"
        mkdir -p "$TMPDIR/work"
        cd "$TMPDIR/work"

        cat > plain.yaml <<'EOF'
        test:
          disks:
            rootPassphrase: root-passphrase-1234
            dataPassphrase: data-passphrase-5678
            emptyPassphrase: ""
            shortPassphrase: "short"
            boundaryPassphrase: "12345678"
        EOF

        age-keygen -o key.txt 2>/dev/null
        recipient="$(age-keygen -y key.txt)"
        sops encrypt --age "$recipient" --input-type yaml --output-type yaml plain.yaml > secrets.yaml
        export SOPS_AGE_KEY_FILE="$PWD/key.txt"

        mkdir -p "$out"

        run_case() {
          name="$1"
          file="$2"
          path="$3"
          expected_error="$4"

          set +e
          stdout="$(${pkgs.lib.getExe decryptSecret} "$file" "$path" test secretsRootPassphrasePath 2>stderr.txt)"
          rc=$?
          set -e

          if [ -z "$expected_error" ]; then
            error_match=yes
          elif grep -qF "$expected_error" stderr.txt; then
            error_match=yes
          else
            error_match=no
          fi

          printf '%s' "$rc" > "$out/$name.rc"
          printf '%s' "$stdout" > "$out/$name.stdout"
          printf '%s' "$error_match" > "$out/$name.err"
        }

        run_case valid "$PWD/secrets.yaml" "['test']['disks']['rootPassphrase']" ""
        run_case boundary "$PWD/secrets.yaml" "['test']['disks']['boundaryPassphrase']" ""
        run_case empty "$PWD/secrets.yaml" "['test']['disks']['emptyPassphrase']" "is empty"
        run_case short "$PWD/secrets.yaml" "['test']['disks']['shortPassphrase']" "too short"
        run_case missing_field "$PWD/secrets.yaml" "['test']['disks']['missing']" "failed to decrypt secret"
        run_case missing_file "$PWD/does-not-exist.yaml" "['test']['disks']['rootPassphrase']" "does not exist"
      '';

  readDecryptSecretCase =
    name:
    let
      read = file: builtins.readFile "${decryptSecretCases}/${name}.${file}";
    in
    {
      rc = read "rc";
      stdout = read "stdout";
      errorMatch = read "err";
    };

  evalDisks =
    {
      dataPoolEnable ? true,
    }:
    (pkgs.lib.evalModules {
      modules = [
        {
          options = {
            disko.devices = pkgs.lib.mkOption {
              type = pkgs.lib.types.anything;
              default = { };
            };
            boot = pkgs.lib.mkOption {
              type = pkgs.lib.types.anything;
              default = { };
            };
            services = pkgs.lib.mkOption {
              type = pkgs.lib.types.anything;
              default = { };
            };
            fileSystems = pkgs.lib.mkOption {
              type = pkgs.lib.types.anything;
              default = { };
            };
          };
        }
        ../modules/disks.nix
        {
          config.skarabox.disks.rootPool = {
            disk1 = "/dev/nvme0n1";
            reservation = "500M";
            bootloader = "uefi";
          };
          config.skarabox.disks.dataPool = {
            enable = dataPoolEnable;
            disk1 = "/dev/sda";
            disk2 = "/dev/sdb";
            reservation = "10G";
          };
        }
      ];
    }).config.disko.devices.zpool;
in
{
  testAddSopsCfg_new_alias = {
    expected = ''
      keys:
      - &a ASOPSKEY
    '';

    expr = exec {
      name = "testAddSopsCfg_new_alias";
      cmd = "alias a ASOPSKEY";
    };
  };

  testAddSopsCfg_new_path_regex = {
    expected = ''
      keys:
      - &a ASOPSKEY
      creation_rules:
      - path_regex: a/b.yaml$
        key_groups:
        - age:
          - *a
    '';

    expr = exec {
      name = "testAddSopsCfg_new_path_regex";
      init = ''
        keys:
        - &a ASOPSKEY
      '';
      cmd = "path-regex a a/b.yaml$";
    };
  };

  testAddSopsCfg_update_alias = {
    expected = ''
      keys:
      - &a ASOPSKEY
      - &b BSOPSKEY
      creation_rules:
      - path_regex: a/b.yaml$
        key_groups:
        - age:
          - *a
    '';

    expr = exec {
      name = "testAddSopsCfg_update_alias";
      init = ''
        keys:
        - &a ASOPSKEY
        creation_rules:
        - path_regex: a/b.yaml$
          key_groups:
          - age:
            - *a
      '';
      cmd = "alias b BSOPSKEY";
    };
  };

  testAddSopsCfg_update_path_regex = {
    expected = ''
      keys:
      - &a ASOPSKEY
      - &b BSOPSKEY
      creation_rules:
      - path_regex: a/b.yaml$
        key_groups:
        - age:
          - *a
          - *b
    '';

    expr = exec {
      name = "testAddSopsCfg_update_path_regex";
      init = ''
        keys:
        - &a ASOPSKEY
        - &b BSOPSKEY
        creation_rules:
        - path_regex: a/b.yaml$
          key_groups:
          - age:
            - *a
      '';
      cmd = "path-regex b a/b.yaml$";
    };
  };

  testAddSopsCfg_append = {
    expected = ''
      keys:
      - &a ASOPSKEY
      creation_rules:
      - path_regex: a/b.yaml$
        key_groups:
        - age:
          - *a
      - path_regex: b/b.yaml$
        key_groups:
        - age:
          - *a
    '';

    expr = exec {
      name = "testAddSopsCfg_append";
      init = ''
        keys:
        - &a ASOPSKEY
        creation_rules:
        - path_regex: a/b.yaml$
          key_groups:
          - age:
            - *a
      '';
      cmd = "path-regex a b/b.yaml$";
    };
  };

  testAddSopsCfg_replace = {
    expected = ''
      keys:
      - &a OTHERSOPSKEY
    '';

    expr = exec {
      name = "testAddSopsCfg_replace";
      init = ''
        keys:
        - &a ASOPSKEY
      '';
      cmd = "alias a OTHERSOPSKEY";
    };
  };

  testAddSopsCfg_replace_with_reference = {
    expected = ''
      keys:
      - &b BSOPSKEY
      - &a OTHERSOPSKEY
      creation_rules:
      - path_regex: a/b.yaml$
        key_groups:
        - age:
          - *a
      - path_regex: b/b.yaml$
        key_groups:
        - age:
          - *b
    '';

    expr = exec {
      name = "testAddSopsCfg_replace";
      init = ''
        keys:
        - &a ASOPSKEY
        - &b BSOPSKEY
        creation_rules:
        - path_regex: a/b.yaml$
          key_groups:
          - age:
            - *a
        - path_regex: b/b.yaml$
          key_groups:
          - age:
            - *b
      '';
      cmd = "alias a OTHERSOPSKEY";
    };
  };

  testSshAuthorizedKeysRejectsMultiLineFile = {
    expected = false;
    expr = (tryEvalSshAuthorizedKey [ multiKeyFile ]).success;
  };

  testSshAuthorizedKeysRejectsEmptyString = {
    expected = false;
    expr = (tryEvalSshAuthorizedKey [ "" ]).success;
  };

  testSshAuthorizedKeysRejectsNewlineTerminatedString = {
    expected = false;
    expr = (tryEvalSshAuthorizedKey [ "${singleKey}\n" ]).success;
  };

  testSshAuthorizedKeysAcceptsNewlineTerminatedFile = {
    expected = [ singleKey ];
    expr = evalSshAuthorizedKey [ singleKeyFile ];
  };

  testSshAuthorizedKeysRejectsScalarString = {
    expected = false;
    expr = (tryEvalSshAuthorizedKey singleKey).success;
  };

  testSshAuthorizedKeysAcceptsStringList = {
    expected = [ singleKey ];
    expr = evalSshAuthorizedKey [ singleKey ];
  };

  testBootsshTrimsNewlineTerminatedAuthorizedKey =
    let
      nixos = import (pkgs.path + "/nixos/lib/eval-config.nix") {
        inherit (pkgs) system;
        modules = [
          ../modules/options.nix
          ../modules/bootssh.nix
          (
            { lib, ... }:
            {
              options.skarabox.staticNetwork = lib.mkOption {
                type = with lib.types; nullOr attrs;
                default = null;
              };

              options.skarabox.disks.rootPool.disk2 = lib.mkOption {
                type = with lib.types; nullOr str;
                default = null;
              };

              config = {
                skarabox.sshAuthorizedKey = singleKeyFile;
                system.stateVersion = "26.11";
              };
            }
          )
        ];
      };
      authorizedKeys = nixos.config.boot.initrd.network.ssh.authorizedKeys;
      authorizedKey = pkgs.lib.head authorizedKeys;
      authorizedKeyMatch = builtins.match ''command="/nix/store/[a-z0-9]+-skarabox-unlock-root/bin/skarabox-unlock-root" (.*)'' authorizedKey;
    in
    {
      expected = true;
      expr = pkgs.lib.length authorizedKeys == 1 && authorizedKeyMatch == [ singleKey ];
    };

  testMultiHostSameArch =
    let
      # Create minimal test flake using the actual skarabox flakeModule
      dummy = pkgs.writeText "dummy" "";
      testFlake = import ../flakeModules/default.nix {
        inherit (pkgs) lib;
        config = {
          skarabox.hosts = {
            server1 = {
              system = "aarch64-linux";
              hostKeyPub = dummy;
              sshAuthorizedKeys = [ dummy ];
            };
            server2 = {
              system = "aarch64-linux";
              hostKeyPub = dummy;
              sshAuthorizedKeys = [ dummy ];
            };
            server3 = {
              system = "x86_64-linux";
              hostKeyPub = dummy;
              sshAuthorizedKeys = [ dummy ];
            };
          };
        };
        inputs = {
          skarabox.nixosModules.skarabox = { };
        };
      };

      # Get the flake outputs
      flakeOutputs = testFlake.config.flake { };

      # Check nixosConfigurations (all three should be present)
      configNames = builtins.sort builtins.lessThan (builtins.attrNames flakeOutputs.nixosConfigurations);

      # Check packages for aarch64-linux (both aarch64 hosts should appear)
      # Filter to just the base host packages (not the -debug-* variants)
      aarch64Packages = builtins.sort builtins.lessThan (
        builtins.filter (name: !(pkgs.lib.hasInfix "-debug-" name)) (
          builtins.attrNames (flakeOutputs.packages."aarch64-linux" or { })
        )
      );

      # Check packages for x86_64-linux (the x86_64 host should appear)
      x86Packages = builtins.sort builtins.lessThan (
        builtins.filter (name: !(pkgs.lib.hasInfix "-debug-" name)) (
          builtins.attrNames (flakeOutputs.packages."x86_64-linux" or { })
        )
      );
    in
    {
      expected = {
        configs = [
          "server1"
          "server2"
          "server3"
        ];
        aarch64Packages = [
          "server1"
          "server2"
        ];
        x86Packages = [ "server3" ];
      };
      expr = {
        configs = configNames;
        aarch64Packages = aarch64Packages;
        x86Packages = x86Packages;
      };
    };

  testDecryptSecretValid = {
    expected = {
      rc = "0";
      stdout = "root-passphrase-1234";
      errorMatch = "yes";
    };
    expr = readDecryptSecretCase "valid";
  };

  testDecryptSecretBoundary = {
    expected = {
      rc = "0";
      stdout = "12345678";
      errorMatch = "yes";
    };
    expr = readDecryptSecretCase "boundary";
  };

  testDecryptSecretEmpty = {
    expected = {
      rc = "1";
      stdout = "";
      errorMatch = "yes";
    };
    expr = readDecryptSecretCase "empty";
  };

  testDecryptSecretShort = {
    expected = {
      rc = "1";
      stdout = "";
      errorMatch = "yes";
    };
    expr = readDecryptSecretCase "short";
  };

  testDecryptSecretMissingField = {
    expected = {
      rc = "1";
      stdout = "";
      errorMatch = "yes";
    };
    expr = readDecryptSecretCase "missing_field";
  };

  testDecryptSecretMissingFile = {
    expected = {
      rc = "1";
      stdout = "";
      errorMatch = "yes";
    };
    expr = readDecryptSecretCase "missing_file";
  };

  testDisksPreCreateHookChecksRootPassphrase = {
    expected = true;
    expr = pkgs.lib.hasInfix "/tmp/root_passphrase" (evalDisks { }).root.preCreateHook;
  };

  testDisksPreCreateHookChecksDataPassphrase = {
    expected = true;
    expr = pkgs.lib.hasInfix "/tmp/data_passphrase" (evalDisks { }).zdata.preCreateHook;
  };

  testDisksPreCreateHookDataPassphraseAbsentWhenDisabled = {
    expected = false;
    expr = (evalDisks { dataPoolEnable = false; }) ? zdata;
  };
}
