# Adding the host

Start by generating the host's SSH host key and Nix store signing key in a directory outside the repository:

```bash
mkdir -p $HOME/bootstrap/hostname/extra/etc/ssh
chmod 700 $HOME/bootstrap
ssh-keygen -t ed25519 -N "" -C root@hostname -f $HOME/bootstrap/hostname/extra/etc/ssh/ssh_host_ed25519_key
nix key generate-secret --key-name hostname.domain-1 > $HOME/bootstrap/hostname/harmonia.secret
nix key convert-secret-to-public < $HOME/bootstrap/hostname/harmonia.secret
```

Keep this directory until the host is deployed, since the installer copies `extra/` from it onto the new system.

## Declaring the host

In [data/hosts.nix](https://git.cmu.dev/ScottyLabs/infrastructure/src/branch/main/data/hosts.nix), add the host under its organization, using the public keys from above:

```nix
scottylabs = {
  hostname = {
    domain = "scottylabs.org";
    system = "x86_64-linux";
    ssh = "ssh-ed25519 AAAAC3... root@hostname";
    cache = "hostname.scottylabs.org-1:...";
  };
};
```

For a new organization, add a new top-level attribute here and add its name to the `inherit` at the top of [secrets.nix](https://git.cmu.dev/ScottyLabs/infrastructure/src/branch/main/secrets.nix).

```nix
inherit (import ./data/hosts.nix)
  neworg
  scottylabs
  studentactivities
  studentgovernment
  thetartan
  ;
```

Then define the host's configuration aspect in `modules/hosts/org/hostname/configuration.nix`, following the pattern of the other hosts:

```nix
{
  flake.modules.nixos.org-hostname-configuration = {
    scottylabs.ipAddress = "<ip-address>";

    system.stateVersion = "27.05";
  };
}
```

Its role in `modules/roles/org/hostname.nix` composes the platform, the host's configuration, and its services:

```nix
{ config, ... }:
{
  flake.modules.nixos.org-hostname.imports = with config.flake.modules.nixos; [
    # Platform
    campus-cloud

    # Services
    org-hostname-configuration
  ];
}
```

Set `system.stateVersion` to the latest NixOS unstable release, which you can check with:

```bash
nix eval --raw .#nixosConfigurations.scottylabs-infra-01.config.system.nixos.release
```

## Encrypting its secrets

In `secrets.nix`, add the host's key to the `all` list and give its harmonia key an entry:

```nix
"secrets/org/hostname/harmonia-signing-key.age".publicKeys = admins ++ [ org.hostname.ssh ];
```

Encrypt the harmonia key:

```bash
ragenix -e secrets/org/hostname/harmonia-signing-key.age --editor "cp $HOME/bootstrap/hostname/harmonia.secret"
```

The secrets encrypted to `all` now need re-encrypting so the host can read them. `ragenix -r` on its own re-encrypts every secret in the repository, so pass it a rules file with only those two:

```bash
cat > $HOME/bootstrap/hostname/rekey.nix <<EOF
let
  repo = "$PWD";
  rules = import "\${repo}/secrets.nix";
in
builtins.listToAttrs (
  map (f: { name = "\${repo}/\${f}"; value = rules.\${f}; }) [
    "secrets/falcon-sensor.age"
    "secrets/nixbuild-ssh-key.age"
  ]
)
EOF
ragenix -r --rules $HOME/bootstrap/hostname/rekey.nix
```

Commit this as `feat: add hostname`, push it to a branch, and open a pull request.

## Creating its OpenBao credentials

Atlantis plans the `openbao` project on the pull request, adding an AppRole for the host. Check that the plan adds only `vault_approle_auth_backend_role.host["hostname"]`, then comment `atlantis apply -p openbao`. The host's check fails until the next commit, which doesn't block the apply.

Once it's applied, read the role ID and create a secret ID:

```bash
export BAO_ADDR=https://secrets.scottylabs.org
bao login -method=oidc
bao read -field=role_id auth/approle/role/hostname/role-id > $HOME/bootstrap/hostname/role-id
bao write -f -field=secret_id auth/approle/role/hostname/secret-id > $HOME/bootstrap/hostname/secret-id
```

Add both to `secrets.nix`:

```nix
"secrets/org/hostname/bao-role-id.age".publicKeys = admins ++ [ org.hostname.ssh ];
"secrets/org/hostname/bao-secret-id.age".publicKeys = admins ++ [ org.hostname.ssh ];
```

Then encrypt them and delete the plaintext copies:

```bash
ragenix -e secrets/org/hostname/bao-role-id.age --editor "cp $HOME/bootstrap/hostname/role-id"
ragenix -e secrets/org/hostname/bao-secret-id.age --editor "cp $HOME/bootstrap/hostname/secret-id"
rm $HOME/bootstrap/hostname/role-id $HOME/bootstrap/hostname/secret-id
```

Commit this as `feat: add openbao credentials for hostname` and push it to the same branch. Keep the pull request open and continue with [Installing NixOS](03-installing-nixos.md).
