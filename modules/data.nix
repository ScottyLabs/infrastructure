{
  _module.args.data = {
    caches = import ../data/caches.nix;
    cloudflareAccount = import ../data/cloudflare-account.nix;
    users = import ../data/users.nix;
  };
}
