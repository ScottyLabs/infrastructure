{
  perSystem =
    { helpers, pkgs, ... }:
    let
      governance = helpers.buildRustService {
        src = ../.;
        paths = [ "crates" ];
        extraSources = [ "crates/governance-tfgen/project-secrets.json" ];
        pname = "governance";
        version = "0.1.0";
        buildArgs.cargoExtraArgs = "--locked -p governance";
      };
    in
    {
      scottylabs.rust.enable = true;

      packages = {
        inherit governance;

        # Runs in the pull request's checkout, which can come from a fork
        governance-atlantis-hook = pkgs.writeShellApplication {
          name = "governance-atlantis-hook";
          runtimeInputs = [
            governance
            pkgs.git
            pkgs.jq
          ];
          text = ''
            if [ -n "$(git ls-files -- generated)" ]; then
              echo "generated/ must not be committed" >&2
              exit 1
            fi

            if git ls-files --stage | grep '^120000 ' >&2; then
              echo "symlinks are not allowed" >&2
              exit 1
            fi

            governance generate
            nix build --out-link generated/governance ${governance}

            # Applying reuses the identities from the plan
            if [ "''${COMMAND_NAME:-}" != apply ]; then
              governance resolve-identities > generated/identities.json
            fi

            base=$(mktemp -d)
            trap 'rm -rf "$base"' EXIT
            source=$(nix flake prefetch --refresh --json "$1" | jq -r .storePath)
            (cd "$base" && governance --data-dir "$source/data" generate --output-dir .)

            governance atlantis --base "$base"
          '';
        };
      };
      tools.governance.package = governance;
    };
}
