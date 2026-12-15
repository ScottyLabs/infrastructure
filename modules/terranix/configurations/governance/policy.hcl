# Manage vault policies (project dev/prod policies)
path "sys/policies/acl/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

# Manage identity groups and aliases
path "identity/group" {
  capabilities = ["create", "update"]
}

path "identity/group/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "identity/group-alias" {
  capabilities = ["create", "update"]
}

path "identity/group-alias/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

# Manage CI identity entities and aliases
path "identity/entity" {
  capabilities = ["create", "update"]
}

path "identity/entity/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "identity/entity-alias" {
  capabilities = ["create", "update"]
}

path "identity/entity-alias/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "identity/lookup/entity" {
  capabilities = ["update"]
}

# Read auth backend config (for mount accessor lookup)
path "sys/auth" {
  capabilities = ["read"]
}

path "sys/mounts/auth/*" {
  capabilities = ["read"]
}

# Allow vault provider to create child tokens
path "auth/token/create" {
  capabilities = ["create", "update"]
}

# LiteLLM master key for governance to call the management API
path "secret/data/infra/litellm-master-key" {
  capabilities = ["read"]
}

# Cloudflare token for governance's email feature
path "secret/data/infra/cloudflare-governance-email" {
  capabilities = ["read"]
}

# Grouper password for governance's grouper axis
path "secret/data/infra/grouper" {
  capabilities = ["read"]
}

# Read shared CI cache credentials (sccache)
path "secret/data/shared/*" {
  capabilities = ["read"]
}
