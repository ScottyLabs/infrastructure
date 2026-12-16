# Getting a VM

## Choosing a hostname

Hostnames follow the pattern `<purpose>-<number>`, such as `infra-01`, `deploy-01`, or `ci-01`. Pick a purpose that describes what the host does. Hosts that share a purpose are numbered in order from `01`, as with `mac-01` and `mac-02`.

## Requesting a VM

If the VM already exists in vSphere, skip to [Registering on NetReg](#registering-on-netreg). Otherwise, request a new Campus Cloud VM from CMU:

1. Visit [this form](https://cmu.service-now.com/go/CampusCloudNewServer).

1. Fill out the form with the following details:

   - Department: the organization that owns the host, such as `ScottyLabs`
   - Proposed Server Name: `hostname.domain`, such as `hostname.scottylabs.org` or `hostname.andrew.cmu.edu`
   - Intended OS: `Other Linux (Specify Below)`
   - Version: `NixOS 26.11` (or the current latest stable version)
   - Public subnet
   - Default configuration: 4 CPUs, 16 GB RAM, 64 GB SSD
   - Oracle String: Available under Finance collection in Vaultwarden

1. Submit the form and wait for the VM to be provisioned by Computing Services.

## Registering on NetReg

Computing Services will include the VM's MAC address in their initial email. If the VM already existed, you can instead find it in vSphere under `Actions -> Edit Settings -> Virtual Hardware` by expanding `Network adapter 1`.

![MAC address](assets/vm-mac-address.png){ height="300" }

Register the MAC address on [NetReg](https://netreg.net.cmu.edu/bin/netreg.pl?op=mach_reg_s1&bmvm=1&building=-1&subnet=1326&subnetNEXT=Continue). This link should have the subnet pre-selected for Campus Cloud VMs, but if it is not, go to `Register a New Machine` and select the subnet `A100 Datacenter - Colocation Public`. Fill out the form with the following details:

- Hostname: `hostname` (select the domain in the dropdown)
- Hardware Address: The MAC address
- Affiliation: the organization that owns the host

If you don't have NetReg permissions, ask someone who does to fill out this form for you.

You must then wait for the public IP to be assigned to the VM, which can take up to 30 minutes. Check that the name resolves in both directions:

```bash
dig +short hostname.domain
dig +short -x <ip-address>
```

If the domain is a Cloudflare zone listed in [data/zones.nix](https://git.cmu.dev/ScottyLabs/infrastructure/src/branch/main/data/zones.nix), the `hosts` terranix configuration also creates an `A` record for the host from `scottylabs.ipAddress`. Hosts under other domains, such as `andrew.cmu.edu`, only have the NetReg record.

## Switching to UEFI

Campus Cloud VMs are managed through vSphere, which is accessed through [Citrix Workspace](https://apps.cmu.edu/). From here, you can select `Campus Cloud vSphere Client`. Install Citrix Viewer when prompted.

![Citrix workspace](assets/citrix-workspace.png){ height="300" }

This will take you to VMware vSphere, where you can log in with your CMU credentials. The username is just your Andrew ID (not the email). From here, navigate to the `VM -> Actions -> Edit Settings`:

![Edit VM settings](assets/vm-edit-settings.png){ height="300" }

Here, you can switch the boot mode from the default (Legacy/BIOS) to UEFI via `VM Options -> Boot Options -> Firmware`:

![VM boot mode](assets/vm-boot-mode.png){ height="300" }
