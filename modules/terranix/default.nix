{ config, lib, ... }:
let
  inherit (config) tofu;
  inherit (config.flake.modules) terranix;
in
{
  options.tofu = lib.mkOption {
    type = lib.types.lazyAttrsOf lib.types.deferredModule;
    default = { };
    description = "OpenTofu projects";
  };

  config.perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations = lib.mapAttrs (name: project: {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          terranix.base
          project
        ]
        # The garage project creates the state buckets
        ++ lib.optionals (name != "garage") [
          terranix.s3-state
          {
            terraform.backend.s3 = {
              bucket = "tofu-${name}";
              key = "terraform.tfstate";
            };
          }
        ];
      }) tofu;
    };
}
