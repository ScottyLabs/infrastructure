{ config, ... }:
let
  inherit (config.flake.dns.dev.cmu) git;
in
{
  flake.modules.nixos.scottylabs-infra-01 =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      updateLockfiles = toString (
        pkgs.writeShellScript "update-lockfiles" ''
          set -euo pipefail
          if [ -f flake.nix ]; then
            nix flake update
          fi
        ''
      );
    in
    {
      services.renovate = {
        enable = true;
        schedule = "weekly";

        runtimePackages = [ config.nix.package ];

        settings = {
          platform = "forgejo";
          endpoint = "https://${git.FQDN}";
          gitAuthor = "renovate <ops+renovate@scottylabs.org>";
          autodiscover = true;
          autodiscoverFilter = [ "ScottyLabs/*" ];
          onboarding = false;
          requireConfig = "optional";

          semanticCommits = "enabled";
          semanticCommitScope = null;
          # Drops the emoji config summary, header and footer
          prBodyTemplate = "{{{table}}}{{{warnings}}}{{{notes}}}{{{changelogs}}}{{{controls}}}";

          enabledManagers = [ "nix" ];
          nix.enabled = true;
          lockFileMaintenance.enabled = true;

          packageRules = [
            {
              matchManagers = [ "nix" ];
              groupName = "lockfiles";
              group.branchTopic = "lockfiles";
              schedule = [ "before 5am on Monday" ];
              commitMessageAction = "update";
              commitMessageTopic = "lockfiles";
              commitMessageExtra = "";
            }
          ];

          allowedCommands = [ "^${lib.escapeRegex updateLockfiles}$" ];
          postUpgradeTasks = {
            commands = [ updateLockfiles ];
            fileFilters = [ "flake.lock" ];
            executionMode = "branch";
          };
        };
      };

      systemd.services.renovate.vault.environmentTemplate = ''
        {{ with secret "secret/data/infra/renovate-forgejo" }}RENOVATE_TOKEN={{ .Data.data.TOKEN }}{{ end }}
      '';
    };

  tofu.renovate = {
    imports = [ config.flake.modules.terranix.forgejo ];

    forgejo.bots.renovate = [
      "write:repository"
      "write:issue"
      "read:organization"
      "read:user"
    ];

    resource.forgejo_team.renovate = {
      organization = "ScottyLabs";
      name = "renovate";
      description = "Renovate";
      permission = "write";
      includes_all_repositories = true;
      units_map = {
        "repo.code" = "write";
        "repo.issues" = "write";
        "repo.pulls" = "write";
      };
    };

    resource.forgejo_team_member.renovate = {
      team_id = "\${forgejo_team.renovate.id}";
      user = "\${forgejo_user.renovate.login}";
    };
  };
}
