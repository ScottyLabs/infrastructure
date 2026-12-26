{
  flake.modules.nixos.scottylabs-signage-01 = {
    networking.wireless = {
      enable = true;
      networks."CMU-DEVICE".authProtocols = [ "NONE" ];
    };
  };
}
