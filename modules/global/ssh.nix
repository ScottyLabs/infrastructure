let
  hostKey = "/etc/ssh/ssh_host_mldsa44_ed25519_key";
  keyType = "ssh-mldsa44-ed25519";
in
{
  flake.modules.nixos.ssh = {
    services.openssh = {
      hostKeys = [
        {
          type = "mldsa44-ed25519";
          path = hostKey;
        }
      ];

      settings = {
        PermitRootLogin = "no";
        PubkeyAcceptedAlgorithms = keyType;
      };
    };
  };

  # nixpkgs' sshd in place of Apple's, which has no mldsa44-ed25519 support
  flake.modules.darwin.ssh =
    { pkgs, ... }:
    let
      sshdConfig = pkgs.writeText "sshd_config" ''
        HostKey ${hostKey}
        PubkeyAcceptedAlgorithms ${keyType}
        PermitRootLogin no
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        AuthorizedKeysCommand /bin/cat /etc/ssh/nix_authorized_keys.d/%u
        AuthorizedKeysCommandUser _sshd
        Subsystem sftp ${pkgs.openssh}/libexec/sftp-server
      '';
    in
    {
      services.openssh.enable = false;

      launchd.daemons.sshd.serviceConfig = {
        ProgramArguments = [
          "${pkgs.openssh}/bin/sshd"
          "-D"
          "-f"
          "${sshdConfig}"
        ];
        KeepAlive = true;
        RunAtLoad = true;
      };
    };
}
