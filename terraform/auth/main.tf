provider "vault" {
}

# durable UI-minted "terraform-infra" token, read from Vault instead of env vars
data "vault_kv_secret_v2" "authentik" {
  mount = "secret"
  name  = "infra/authentik"
}

provider "authentik" {
  url   = "https://auth.generalprogramming.org"
  token = data.vault_kv_secret_v2.authentik.data["token"]
}

terraform {
  backend "s3" {}

  required_providers {
    authentik = {
      source = "goauthentik/authentik"
      # >= 2026.5: older providers lack `grant_types`, and a provider created
      # through them gets an EMPTY grant list on a 2026.5 server -- every
      # login then fails with "Invalid grant_type for provider".
      version = ">= 2026.5.1"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

module "authentik" {
  source   = "./authentik"
}

module "authentik_app_grafana" {
  source      = "./authentik/app-grafana"
  group_uuids = module.authentik.group_uuids
}

module "authentik_app_matrix_owo" {
  source      = "./authentik/app-matrix"
  group_uuids = module.authentik.group_uuids
}

module "authentik_app_netbox" {
  source      = "./authentik/app-netbox"
  group_uuids = module.authentik.group_uuids
}

module "authentik_app_harbor" {
  source      = "./authentik/app-harbor"
  group_uuids = module.authentik.group_uuids
}

module "authentik_app_argocd_sea1" {
  source      = "./authentik/app-argocd"
  group_uuids = module.authentik.group_uuids
  domain = "https://sea1-argo.generalprogramming.org"
  cluster = "sea1"
  slug = "argocd_sea1"
}

module "authentik_app_wiki" {
  source   = "./authentik/app-wiki"
  username = "erin"
}

module "authentik_app_inventory" {
  source   = "./authentik/app-inventory"
  username = "erin"
}

module "authentik_app_sugar" {
  source   = "./authentik/app-sugar"
  username = "erin"
}
