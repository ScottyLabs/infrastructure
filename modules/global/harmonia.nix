{
  data,
  inputs,
  lib,
  ...
}:
let
  # macOS's AirPlay Receiver holds 5000
  port = 5001;

  harmonia =
    { config, ... }:

    {
      options.scottylabs.harmonia = {
        port = lib.mkOption {
          type = lib.types.port;
          default = port;
          readOnly = true;
          description = "Port harmonia serves this host's store on";
        };

        publicDomain = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Domain that serves this host's store publicly";
          example = "cache.scottylabs.org";
        };
      };

      config = {
        sops.secrets.harmonia-signing-key = { };

        services.harmonia.cache = {
          enable = true;
          signKeyPaths = [ config.sops.secrets.harmonia-signing-key.path ];
          settings.bind = "[::]:${toString port}";
        };

        services.ncro.settings.upstreams =
          lib.mapAttrsToList
            (_: host: {
              url = "http://${host.config.networking.hostName}.tail.scottylabs.org:${toString port}";
              # Ahead of the public caches when latencies tie
              priority = 5;
              public_key =
                data.hosts.${host.config.scottylabs.organization}.${host.config.networking.hostName}.cache;
            })
            (
              lib.removeAttrs (inputs.self.nixosConfigurations // inputs.self.darwinConfigurations) [
                "${config.scottylabs.organization}-${config.networking.hostName}"
              ]
            );
      };
    };
in
{
  flake.modules.nixos.harmonia =
    { config, ... }:

    let
      cfg = config.scottylabs.harmonia;
    in
    {
      imports = [ harmonia ];

      sops.secrets.harmonia-signing-key.restartUnits = [ "harmonia.service" ];

      services.caddy.virtualHosts = lib.mkIf (cfg.publicDomain != null) {
        ${cfg.publicDomain}.extraConfig = ''
          reverse_proxy 127.0.0.1:${toString cfg.port}
        '';
      };
    };

  flake.modules.darwin.harmonia =
    { config, ... }:

    let
      hashKey = "$(shasum -a 256 ${config.sops.secrets.harmonia-signing-key.path} 2>/dev/null || true)";
    in
    {
      imports = [ harmonia ];

      sops.secrets.harmonia-signing-key.owner = "_harmonia";

      # TODO: sops-nix only supports restartUnits on NixOS
      system.activationScripts = {
        preActivation.text = ''
          harmoniaKey=${hashKey}
        '';
        # After sops-nix installs secrets with mkAfter
        postActivation.text = lib.mkOrder 1600 ''
          if [[ "$harmoniaKey" != "${hashKey}" ]]; then
            echo "restarting harmonia for its new signing key" >&2
            launchctl kickstart -k system/org.nixos.harmonia
          fi
        '';
      };
    };
}
