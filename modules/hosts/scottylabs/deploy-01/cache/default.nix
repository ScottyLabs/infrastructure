{
  lib,
  ...
}:
let
  # Held by nixbot on infra-01
  pushKey = lib.fileContents ./nixbot-push.pub;
  rootsKey = lib.fileContents ./nixbot-roots.pub;
in
{
  flake.dns.org.scottylabs.cache = {
    HOST = "scottylabs-deploy-01";
    PROXY.port = 5001;
    STATE = "cache";
    COMMENT = "Public binary cache served by harmonia on deploy-01";
    PROBE.path = "/nix-cache-info";
  };

  flake.modules.nixos.scottylabs-deploy-01 =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      gcroots = "/nix/var/nix/gcroots/nixbot";

      roots = pkgs.writeShellApplication {
        name = "nixbot-cache-roots";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          payload=$(cat)
          dir=${gcroots}/$(jq -r '.project | @uri' <<<"$payload")

          new=$(mktemp -d "$dir.XXXXXX")
          jq -r '.attributes[] | select(.drv_path != null) | [(.attr | @uri), .drv_path] | @tsv' <<<"$payload" |
            while IFS=$'\t' read -r attr drv; do
              if [ -e "$drv" ]; then
                ln -s "$drv" "$new/$attr"
              fi
            done

          rm -rf "$dir"
          mv "$new" "$dir"
        '';
      };
    in
    {
      users.users.nixbot = {
        isSystemUser = true;
        group = "nixbot";
        useDefaultShell = true;
        openssh.authorizedKeys.keys = [
          ''command="${config.nix.package}/bin/nix-daemon --stdio",restrict ${pushKey}''
          ''command="${lib.getExe roots}",restrict ${rootsKey}''
        ];
      };
      users.groups.nixbot = { };

      # nix copy --no-check-sigs needs a trusted user
      nix.settings.trusted-users = [ "nixbot" ];

      # A rooted derivation keeps its whole build closure
      nix.settings.keep-outputs = true;

      systemd.tmpfiles.rules = [ "d ${gcroots} 0755 nixbot nixbot -" ];

      nix.gc.automatic = lib.mkForce false;
      services.harmonia.gc = {
        enable = true;
        automatic = true;
        keepRecent = "7d";
        deleteOlderThan = "7d";
      };
    };
}
