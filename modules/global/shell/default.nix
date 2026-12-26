{
  config,
  data,
  inputs,
  ...
}:
let
  hm = config.flake.modules.homeManager.shell;

  # lets nixbot log in as deploy
  nixbotKey = ./nixbot-deploy.pub;
in
{
  flake.modules.nixos.global =
    { lib, ... }:

    {
      imports = [ inputs.home-manager.nixosModules.home-manager ];

      users.users =
        (builtins.mapAttrs (_: user: {
          isNormalUser = true;
          extraGroups = [
            "wheel"
            "docker"
          ];
          openssh.authorizedKeys.keyFiles = [ user.ssh ];
        }) data.users)
        // {
          deploy = {
            isNormalUser = true;
            openssh.authorizedKeys.keyFiles = map (user: user.ssh) (builtins.attrValues data.users) ++ [
              nixbotKey
            ];
          };
        };

      security.sudo.extraRules = [
        {
          users = [ "deploy" ];
          commands = [
            {
              command = "ALL";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
      nix.settings.trusted-users = [ "deploy" ];

      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.backupFileExtension = "backup";

      home-manager.users = lib.genAttrs (builtins.attrNames data.users) (_: hm);
    };

  flake.modules.darwin.global =
    { config, ... }:
    {
      imports = [ inputs.home-manager.darwinModules.home-manager ];

      # deploy account deploy-rs and nixbot connect as
      users.knownUsers = [ "deploy" ];
      users.users.deploy = {
        uid = 550;
        home = "/Users/deploy";
        createHome = true;
        shell = "/bin/zsh";
        openssh.authorizedKeys.keyFiles = map (user: user.ssh) (builtins.attrValues data.users) ++ [
          nixbotKey
        ];
      };

      security.sudo.extraConfig = "deploy ALL=(ALL) NOPASSWD: ALL";

      nix.settings.trusted-users = [ "deploy" ];

      # grant deploy SSH access when Remote Login is restricted to specific users
      system.activationScripts.postActivation.text = ''
        if /usr/sbin/dseditgroup -o read com.apple.access_ssh >/dev/null 2>&1; then
          /usr/sbin/dseditgroup -o edit -a deploy -t user com.apple.access_ssh
        fi
      '';

      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.backupFileExtension = "backup";

      # admin home path so home-manager can target the account
      users.users.${config.system.primaryUser}.home = "/Users/${config.system.primaryUser}";
      home-manager.users.${config.system.primaryUser} = hm;
      home-manager.users.deploy = hm;
    };

  flake.modules.homeManager.shell =
    { lib, pkgs, ... }:
    {
      home.stateVersion = "25.11";
      home.packages = with pkgs; [
        eza
        bat
        fastfetch
      ];

      programs.zsh = {
        enable = true;
        enableCompletion = true;

        shellAliases = {
          cat = "bat --style=plain --paging=never";
        };

        initContent = lib.mkMerge [
          (lib.mkBefore ''
            zstyle ':omz:plugins:eza' 'git-status' yes
            zstyle ':omz:plugins:eza' 'icons' yes
          '')
          ''
            fastfetch
          ''
        ];

        oh-my-zsh = {
          enable = true;
          plugins = [ "eza" ];
        };
      };

      programs.starship = {
        enable = true;
        enableZshIntegration = true;
      };

      programs.zoxide = {
        enable = true;
        enableZshIntegration = true;
        options = [ "--cmd cd" ];
      };
    };
}
