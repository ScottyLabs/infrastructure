{ config, ... }:
{
  flake.modules.nixos.mele-cyber-x1 =
    { ... }:
    {
      imports = [
        config.flake.modules.nixos.mele-cyber-x1-disk
        config.flake.modules.nixos.zram-swap
      ];

      # Use grub instead of systemd-boot default
      boot.loader.grub = {
        enable = true;
        efiSupport = true;
        device = "nodev";
        configurationLimit = 5;
      };
      boot.loader.efi.canTouchEfiVariables = true;

      # Needed for Wayland/cage compositor
      hardware.graphics.enable = true;
      services.seatd.enable = true;

      # i915 GuC/DMC firmware for the Alder Lake-N iGPU
      hardware.enableRedistributableFirmware = true;

      # KMS before plymouth, else simpledrm handover kills the splash
      boot.initrd.kernelModules = [ "i915" ];

      # Mele Cyber X1 has no serial port
      systemd.services."serial-getty@ttyS0".enable = false;

      # QEMU
      virtualisation.vmVariant = {
        virtualisation.qemu.options = [
          "-device virtio-vga-gl"
          "-display sdl,gl=on"
        ];
        environment.sessionVariables = {
          WLR_NO_HARDWARE_CURSORS = "1";
        };
      };

      services.qemuGuest.enable = true;
    };
}
