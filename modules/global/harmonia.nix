{ config, lib, ... }:
let
  inherit (config.dns) hosts;
  # Default 5000 is taken by AirPlay Receiver on macOS
  port = toString config.flake.dns.org.scottylabs.cache.PROXY.port;

  harmonia =
    { config, host, ... }:

    {
      services.harmonia.cache = {
        enable = true;
        signKeyPaths = [ config.sops.secrets.harmonia-signing-key.path ];
        settings.bind = "[::]:${port}";
      };

      services.ncro.settings.upstreams = map (other: {
        url = "http://${other.TAILNET}:${port}";
        # Ahead of the public caches when latencies tie
        priority = 5;
        public_key = other.CACHE;
      }) (lib.attrValues (removeAttrs hosts [ host.SYSTEM.id ]));
    };
in
{
  dns.node =
    { config, ... }:
    {
      options.CACHE = lib.mkOption {
        type = lib.types.str;
        description = "Public key of the host's binary cache";
      };

      config.SECRETS.harmonia-signing-key = lib.mkIf (config.SYSTEM != null) {
        owner = lib.mkIf config.SYSTEM.isDarwin "_harmonia";
        # TODO: sops-nix only supports restartUnits on NixOS
        restartUnits = lib.optional (!config.SYSTEM.isDarwin) "harmonia.service";
      };
    };

  flake.modules.nixos.global.imports = [ harmonia ];

  flake.modules.darwin.global =
    { config, ... }:

    let
      hashKey = "$(shasum -a 256 ${config.sops.secrets.harmonia-signing-key.path} 2>/dev/null || true)";
    in
    {
      imports = [ harmonia ];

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
