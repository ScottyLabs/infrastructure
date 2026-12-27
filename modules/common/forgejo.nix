{
  flake.modules.nixos.forgejo =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:

    let
      inherit (config.services.forgejo) customDir;

      public = pkgs.linkFarm "forgejo-public" config.scottylabs.forgejo.public;

      lix = "${inputs.nix-forgejo}/blobs/lix-theme";
      catppuccin = inputs.catppuccin.packages.${pkgs.stdenv.hostPlatform.system}.gitea;

      themes = {
        lix-auto = {
          label = "Lix (follow system theme)";
          dir = lix;
        };
        lix-light = {
          label = "Lix light";
          dir = lix;
        };
        lix-dark = {
          label = "Lix dark";
          dir = lix;
        };
        catppuccin-mocha-mauve = {
          label = "Catppuccin Mocha (dark)";
          dir = catppuccin;
        };
        catppuccin-latte-mauve = {
          label = "Catppuccin Latte (light)";
          dir = catppuccin;
        };
      };

      labels = pkgs.writeText "theme-labels.json" (
        builtins.toJSON (
          lib.mapAttrs' (name: theme: lib.nameValuePair "themes.names.${name}" theme.label) themes
        )
      );

      options = pkgs.linkFarm "forgejo-options" {
        "locale_next/locale_en-US.json" =
          pkgs.runCommand "locale_en-US.json" { nativeBuildInputs = [ pkgs.jq ]; }
            ''
              jq -s add ${config.services.forgejo.package.src}/options/locale_next/locale_en-US.json ${labels} > $out
            '';
      };
    in
    {
      options.scottylabs.forgejo.public = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = { };
        description = "Files in Forgejo's public folder";
      };

      config = {
        scottylabs.forgejo.public = lib.mapAttrs' (
          name: theme: lib.nameValuePair "assets/css/theme-${name}.css" "${theme.dir}/theme-${name}.css"
        ) themes;

        services.forgejo.settings.ui = {
          DEFAULT_THEME = "lix-auto";
          THEMES = lib.concatStringsSep "," (
            lib.attrNames themes
            ++ [
              "forgejo-auto"
              "forgejo-light"
              "forgejo-dark"
              "gitea-auto"
              "gitea-light"
              "gitea-dark"
              "forgejo-auto-deuteranopia-protanopia"
              "forgejo-light-deuteranopia-protanopia"
              "forgejo-dark-deuteranopia-protanopia"
              "forgejo-auto-tritanopia"
              "forgejo-light-tritanopia"
              "forgejo-dark-tritanopia"
            ]
          );
        };

        systemd.tmpfiles.rules = [
          "L+ ${customDir}/public - - - - ${public}"
          "L+ ${customDir}/options - - - - ${options}"
        ];
        systemd.services.forgejo.restartTriggers = [
          public
          options
        ];
      };
    };
}
