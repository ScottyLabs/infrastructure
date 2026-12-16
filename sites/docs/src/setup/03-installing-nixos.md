# Installing NixOS

Before continuing, you should first have a local NixOS installation ISO. Download the latest 64-bit Intel/AMD *Minimal ISO* from the [NixOS download page](https://nixos.org/download/#nixos-iso).

Do not power on the VM yet. First, you need to mount the NixOS installation ISO. Press "Launch Remote Console":

![Launch remote console](assets/vm-remote-console.png){ height="300" }

Once it opens, navigate to `VMRC -> Manage -> Virtual Machine Settings`:

![Virtual machine settings](assets/virtual-machine-settings.png){ height="300" }

Then, navigate to `CD/DVD drive 1 -> Connection -> Location`, select `Local Client`, and press `Use ISO Image file`, which opens a file dialog. If you are prompted to choose an access level for Citrix, `Read Only` is sufficient.

After navigating to your local ISO file, enable `Connect at power on`, and then power on the VM.

![Mount ISO](assets/mount-iso.png){ height="300" }

According to Computing Services, "there are usually a couple ways of mounting an ISO on a VM, but we have an extra layer of indirection in getting to Campus Cloud." This means we can't upload directly to the shared datastore, `shared_vast-01_colomedia`, as trying to do so results in a certificate error. The ISO has to be selected from within VMware Remote Console.

Once the VMware Remote Console is powered on, you should see the NixOS boot menu, where either the `(Linux LTS)` option or the one with the latest kernel boots into the live environment. Then set a throwaway root password for the installer to connect with:

```bash
sudo passwd root
```

## Running the installer

Wait for the pull request's checks to pass, including the build of the new host. Then, from the repository on your own machine, with the pull request's branch checked out, run the installer:

```bash
nix run github:nix-community/nixos-anywhere -- \
  --option accept-flake-config true \
  --flake .#org-hostname \
  --extra-files $HOME/bootstrap/hostname/extra \
  --target-host root@<ip-address>
```

When prompted, enter the root password you set previously. The installer partitions and formats the disk, installs the host's configuration along with the SSH host key and age identity from `extra/`, and reboots the VM.

Once it finishes, check that the VM booted into the installed system by comparing the host key it presents with the one you generated:

```bash
ssh-keyscan -t mldsa44-ed25519 <ip-address>
cat $HOME/bootstrap/hostname/extra/etc/ssh/ssh_host_mldsa44_ed25519_key.pub
```

Finally, unmount the ISO in `VMRC -> Manage -> Virtual Machine Settings` by disabling `Connect at power on` under `CD/DVD drive 1`.

## Checking the host

SSH in with your Andrew ID:

```bash
ssh andrewid@hostname.domain
```

Then check that the host came up cleanly:

```bash
systemctl --failed
sudo ls /run/secrets
journalctl -u vault-agent-default | grep "authentication successful"
tailscale status --self --peers=false
```

There should be no failed units, and `/run/secrets` should contain `bao-role-id`, `bao-secret-id`, `falcon-sensor`, `harmonia-signing-key`, and `nixbuild-ssh-key`.

## Merging

Merge the pull request. Once `main` builds, nixbot deploys the new host, which you can confirm on it with:

```bash
journalctl -u nixbot-switch-to-configuration
```

Then delete the bootstrap directory:

```bash
rm -r $HOME/bootstrap/hostname
```
