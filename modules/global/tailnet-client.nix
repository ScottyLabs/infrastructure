{
  config,
  lib,
  tailnet,
  ...
}:
let
  inherit (config.flake.dns.org.scottylabs) headscale;
  loginServer = "https://${headscale.FQDN}";
in
{
  _module.args.tailnet.domain = "tail.scottylabs.org";

  dns.node =
    { config, ... }:
    {
      options.TAILNET = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = "${config.SYSTEM.name}.${tailnet.domain}";
        description = "MagicDNS name of the host";
      };

      config.SECRETS.headscale-authkey = lib.mkIf (config.SYSTEM != null && config.SYSTEM.isDarwin) {
        file = "macs";
      };
    };

  flake.modules.nixos.global =
    {
      config,
      pkgs,
      ...
    }:

    {
      services.tailscale = {
        enable = true;
        openFirewall = true;
        authKeyFile = "/run/credentials/tailscaled.service/HEADSCALE_AUTHKEY";
        extraUpFlags = [
          "--login-server=${loginServer}"
          "--hostname=${config.networking.hostName}"
        ];
      };

      systemd.services.tailscaled.vault.infraSecrets.HEADSCALE_AUTHKEY = {
        path = "headscale";
        key = "HEADSCALE_AUTHKEY";
      };

      networking.firewall.trustedInterfaces = [ "tailscale0" ];

      # Enable UDP GRO forwarding on boot
      systemd.services.tailscale-udp-gro = {
        description = "Enable UDP GRO forwarding for Tailscale";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          NETDEV=$(${pkgs.iproute2}/bin/ip -o route get 8.8.8.8 | cut -f 5 -d " ")
          if [ -n "$NETDEV" ]; then
            ${pkgs.ethtool}/bin/ethtool -K $NETDEV rx-udp-gro-forwarding on rx-gro-list off || true
          fi
        '';
      };
    };

  flake.modules.darwin.global =
    { config, ... }:

    {
      services.tailscale = {
        enable = true;
        authKeyFile = config.sops.secrets.headscale-authkey.path;
        extraUpFlags = [
          "--login-server=${loginServer}"
          "--hostname=${config.networking.hostName}"
        ];
      };
    };
}
