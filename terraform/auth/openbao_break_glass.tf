# Way into OpenBao when authentik is down: one local account with a long random
# password, kept in the owner's password manager. The account itself is made by
# hand, so its password never reaches the Terraform state. Every login raises
# OpenBaoBreakGlassUsed. See docs/nix/vault-server.md.

resource "vault_auth_backend" "userpass" {
  type        = "userpass"
  path        = "userpass"
  description = "Break-glass account only; people sign in through oidc/"
}
