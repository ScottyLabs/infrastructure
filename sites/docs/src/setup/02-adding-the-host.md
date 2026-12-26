# Adding the host

Start by generating the host's SSH host key, its age identity, and its Nix store signing key. Their private halves go in `$HOME/bootstrap/hostname`, outside the repository, while the public halves of the first two go in `data/host-keys/`:

```bash
extra=$HOME/bootstrap/hostname/extra
mkdir -p $extra/etc/ssh $extra/var/lib/sops-nix data/host-keys/org
chmod 700 $HOME/bootstrap $extra/var/lib/sops-nix
ssh-keygen -t mldsa44-ed25519 -N "" -C "" -f $extra/etc/ssh/ssh_host_mldsa44_ed25519_key
ssh-keygen -y -f $extra/etc/ssh/ssh_host_mldsa44_ed25519_key > data/host-keys/org/hostname.mldsa44-ed25519.pub
age-keygen -o $extra/var/lib/sops-nix/key.txt
age-keygen -y $extra/var/lib/sops-nix/key.txt > data/host-keys/org/hostname.age.pub
nix key generate-secret --key-name hostname.domain-1 > $HOME/bootstrap/hostname/harmonia.secret
nix key convert-secret-to-public < $HOME/bootstrap/hostname/harmonia.secret
```

Keep `$HOME/bootstrap/hostname` until the host is deployed. The installer copies `extra/` onto the new system.

## Declaring the host

In `modules/hosts/org/hostname/configuration.nix`, add the host under its reversed domain name, using the harmonia public key from above, and import its platform:

```nix
{ config, ... }:
{
  flake.dns.org.scottylabs.hostname = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "org";
    };
    A = "<ip-address>";
    CACHE = "hostname.scottylabs.org-1:...";
  };

  flake.modules.nixos.org-hostname = {
    imports = [ config.flake.modules.nixos.campus-cloud ];

    system.stateVersion = "27.05";
  };
}
```

Set `system.stateVersion` to the latest NixOS unstable release, which you can check with:

```bash
nix eval --raw .#nixosConfigurations.scottylabs-infra-01.config.system.nixos.release
```

## Encrypting its secrets

The host's secrets live in `secrets/org/hostname.yaml`. Regenerate `.sops.yaml` so it has a rule for that file and lists the host as a reader of `secrets/all.yaml`:

```bash
update-sops-config
```

Re-encrypt `secrets/all.yaml` so the host can read it, then create the host's file with its harmonia key:

```bash
sops updatekeys -y secrets/all.yaml
jq -n --rawfile key $HOME/bootstrap/hostname/harmonia.secret '{"harmonia-signing-key": $key}' \
  | sops encrypt --filename-override secrets/org/hostname.yaml --input-type json --output-type yaml /dev/stdin \
  > secrets/org/hostname.yaml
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

Add both to the host's file and delete the plaintext copies:

```bash
sops set secrets/org/hostname.yaml '["bao-role-id"]' "$(jq -Rs . < $HOME/bootstrap/hostname/role-id)"
sops set secrets/org/hostname.yaml '["bao-secret-id"]' "$(jq -Rs . < $HOME/bootstrap/hostname/secret-id)"
rm $HOME/bootstrap/hostname/role-id $HOME/bootstrap/hostname/secret-id
```

Commit this as `feat: add openbao credentials for hostname` and push it to the same branch. Keep the pull request open and continue with [Installing NixOS](03-installing-nixos.md).
