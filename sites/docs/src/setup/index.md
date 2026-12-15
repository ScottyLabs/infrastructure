# Setting up a host

1. [Getting a VM](01-getting-a-vm.md)
1. [Adding the host](02-adding-the-host.md)
1. [Installing NixOS](03-installing-nixos.md)

## Before you start

You need:

- access to the `Campus Cloud vSphere Client` in [Citrix Workspace](https://apps.cmu.edu/)
- membership in the DevOps team, declared in governance's [data/teams/devops.yaml](https://git.cmu.dev/ScottyLabs/governance/src/branch/main/data/teams/devops.yaml)
- NetReg permissions, if you are registering the VM yourself

If you don't have a user entry yet, add a new attribute to the `users` set in [data/users.nix](https://git.cmu.dev/ScottyLabs/infrastructure/src/branch/main/data/users.nix), mapping your Andrew ID to your SSH public key string.

If you don't have an SSH key, generate one:

```bash
ssh-keygen -t ed25519 -C "your@email.com"
```

Then copy your public key:

```bash
cat ~/.ssh/id_ed25519.pub
```

Copy the output and add it as your user entry's value. Make sure to add it as a signing key on [git.cmu.dev](https://git.cmu.dev/user/settings/keys) (and optionally [GitHub](https://github.com/settings/keys)) so commits show as `Verified`.

Run the commands in these guides from the repository root, inside `nix develop`.
