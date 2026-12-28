locals {
  # Only the secret *names* are unwrapped for for_each; values stay sensitive.
  repo_secret_keys = nonsensitive(toset(keys(var.repo_secrets)))
  env_secret_keys  = nonsensitive(toset(keys(var.env_secrets)))
}


# ─── Fetch repo data ──────────────────────────────────────────────────────────
data "github_repository" "repo" {
  name = var.github_repo
}

# ─── Repository secrets ───────────────────────────────────────────────────────
resource "github_actions_secret" "repo" {
  for_each = local.repo_secret_keys

  repository  = data.github_repository.repo.name
  secret_name = each.key
  value       = var.repo_secrets[each.key]
}

# The environment itself is not managed here: creating it needs a token with
# Administration access. It must already exist (GitHub creates it the first time a
# workflow job uses it, or add it under Settings → Environments).
# ─── Environment secrets (production) ────────────────────────────────────────
resource "github_actions_environment_secret" "env" {
  for_each = local.env_secret_keys

  repository  = data.github_repository.repo.name
  environment = var.environment_name
  secret_name = each.key
  value       = var.env_secrets[each.key]
}