resource "authentik_group" "users" {
  name = "users"
}

resource "authentik_group" "admins" {
  name         = "admins"
  parents      = [authentik_group.users.id]
  is_superuser = true
}

# Full rights in OpenBao (policy superadmin). Kept apart from `admins`, which
# every other application also maps to its own admin role.
resource "authentik_group" "superadmins" {
  name    = "superadmins"
  parents = [authentik_group.users.id]
  users   = [data.authentik_user.owner.id]
}

data "authentik_user" "owner" {
  username = "erin"
}

output "group_uuids" {
  description = "UUIDs of the Authentik groups"
  value = {
    users       = authentik_group.users.id
    admins      = authentik_group.admins.id
    superadmins = authentik_group.superadmins.id
  }
}
