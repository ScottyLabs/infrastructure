# Setting up a host

1. [Getting a VM](01-getting-a-vm.md)
1. [Adding the host](02-adding-the-host.md)
1. [Installing NixOS](03-installing-nixos.md)

## Before you start

You need:

- access to the `Campus Cloud vSphere Client` in [Citrix Workspace](https://apps.cmu.edu/)
- membership in the DevOps team, declared in governance's [data/teams/devops.yaml](https://git.cmu.dev/ScottyLabs/governance/src/branch/main/data/teams/devops.yaml)
- NetReg permissions, if you are registering the VM yourself

Run the commands in these guides from the repository root, inside `nix develop`. The dev shell provides an OpenSSH that can generate `mldsa44-ed25519` keys, along with `age` and `sops` for secrets, `bao` for OpenBao, and the repository's `update-sops-config`.

If you don't have a user entry yet, add one to [data/users.nix](https://git.cmu.dev/ScottyLabs/infrastructure/src/branch/main/data/users.nix) with your Andrew ID, pointing at your SSH public key and your age recipient:

```nix
andrewid = {
  ssh = ./user-keys/andrewid.mldsa44-ed25519.pub;
  age = ./user-keys/andrewid.age.pub;
};
```

Hosts only accept `mldsa44-ed25519` SSH keys. Generate one and copy its public half into the repository:

```bash
ssh-keygen -t mldsa44-ed25519 -C "your@email.com"
cp ~/.ssh/id_mldsa44_ed25519.pub data/user-keys/andrewid.mldsa44-ed25519.pub
```

Then generate an age identity for decrypting secrets, and copy its recipient into the repository. On macOS, sops looks in `~/Library/Application Support/sops/age/keys.txt` instead:

```bash
mkdir -p ~/.config/sops/age
age-keygen -o ~/.config/sops/age/keys.txt
age-keygen -y ~/.config/sops/age/keys.txt > data/user-keys/andrewid.age.pub
```

Someone who can already decrypt the secrets can then run `update-sops-config` and `sops updatekeys -y` on each file under `secrets/` to add you.

Make sure to add your SSH key as a signing key on [git.cmu.dev](https://git.cmu.dev/user/settings/keys) (and optionally [GitHub](https://github.com/settings/keys)) so commits show as `Verified`.
