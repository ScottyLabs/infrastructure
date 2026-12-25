{
  _module.args.data = {
    caches = import ../data/caches.nix;
    cloudflareAccount = import ../data/cloudflare-account.nix;
    hosts = import ../data/hosts.nix;
    ports = import ../data/ports.nix;
    retention = import ../data/retention.nix;
    users = import ../data/users.nix;
    zones = import ../data/zones.nix;
  };
}
