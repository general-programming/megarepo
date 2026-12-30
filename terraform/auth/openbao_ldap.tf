# LDAP (FreeIPA) stays as the way into OpenBao when authentik is down. The mount
# itself was made by hand and holds the bind password, so only this setting is
# managed here.
#
# The engine is an external plugin (nix/pkgs/openbao-auth-ldap.nix). A mount
# pinned to a version that the server no longer has stops answering after the
# next restart; "latest" follows whatever is installed.
resource "vault_generic_endpoint" "ldap_plugin_version" {
  path                 = "sys/auth/ldap/tune"
  disable_delete       = true
  ignore_absent_fields = true

  data_json = jsonencode({
    plugin_version = "latest"
  })
}
