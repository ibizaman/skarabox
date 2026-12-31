{ pkgs, sops }:
pkgs.writeShellApplication {
  name = "skarabox-decrypt-secret";

  runtimeInputs = [
    sops
  ];

  text = ''
    if [ "$#" -ne 4 ]; then
      echo "Usage: $0 <secrets-file> <extract-path> <host> <option>" >&2
      exit 1
    fi

    secrets_file="$1"
    extract_path="$2"
    host="$3"
    option="$4"

    if [ ! -f "$secrets_file" ]; then
      echo "Error: SOPS secrets file '$secrets_file' (configured via skarabox.hosts.$host.secretsFilePath) does not exist or is not a regular file." >&2
      exit 1
    fi

    if ! value="$(sops decrypt --extract "$extract_path" "$secrets_file")"; then
      echo "Error: failed to decrypt secret at '$extract_path' from '$secrets_file' (configured via skarabox.hosts.$host.$option and skarabox.hosts.$host.secretsFilePath)." >&2
      exit 1
    fi

    if [ -z "$value" ]; then
      echo "Error: secret at '$extract_path' from '$secrets_file' (configured via skarabox.hosts.$host.$option) is empty." >&2
      exit 1
    fi

    if [ "''${#value}" -lt 8 ]; then
      echo "Error: secret at '$extract_path' from '$secrets_file' (configured via skarabox.hosts.$host.$option) is too short (minimum 8 characters)." >&2
      exit 1
    fi

    printf '%s' "$value"
  '';
}
