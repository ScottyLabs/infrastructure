# shellcheck shell=bash

# Keep every project available for manual commands, including when no plan is needed.
config=$(nix build --no-link --print-out-paths .#atlantis-yaml)

if head=$(nix build --no-link --print-out-paths .#atlantis-config-hashes) &&
   base=$(nix build --no-link --print-out-paths --refresh "$1#atlantis-config-hashes"); then
  output=$(mktemp)
  trap 'rm -f "$output"' EXIT

  jq --slurpfile head "$head" --slurpfile base "$base" '
    .projects[] |= (.autoplan.enabled = (
      $head[0][.name] == null or $head[0][.name] != $base[0][.name]
    ))
  ' "$config" > "$output"
  config=$output
else
  # Older branches may not export hashes yet.
  echo "Cannot compare Terraform configurations, autoplanning all projects" >&2
fi

install -m 644 "$config" atlantis.yaml
