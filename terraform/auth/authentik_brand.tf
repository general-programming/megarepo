# The only authentik brand, so every sign-in and every application uses it. It was
# made by authentik and imported here.
#
# Taking this resource out of the code deletes the brand, and prevent_destroy cannot
# stop that because it goes with it. To undo a setting, remove only its line.

import {
  to = authentik_brand.default
  id = "042c7c34-030f-4b1a-9d25-aaf50e44f484"
}

resource "authentik_brand" "default" {
  domain           = "authentik-default"
  default          = true
  branding_logo    = "/static/dist/assets/icons/icon_left_brand.svg"
  branding_favicon = "/static/dist/assets/icons/icon.png"

  flow_authentication = data.authentik_flow.brand["default-authentication-flow"].id
  flow_invalidation   = data.authentik_flow.brand["default-invalidation-flow"].id
  flow_user_settings  = data.authentik_flow.brand["default-user-settings-flow"].id
  flow_device_code    = authentik_flow.device_code.uuid

  # The approval page opens last, when these have lost the grant and sugar asks.
  depends_on = [
    module.authentik_app_argocd_sea1,
    module.authentik_app_grafana,
    module.authentik_app_matrix_owo,
    module.authentik_app_netbox,
    module.authentik_app_sugar,
  ]

  lifecycle {
    prevent_destroy = true
  }
}

data "authentik_flow" "brand" {
  for_each = toset([
    "default-authentication-flow",
    "default-invalidation-flow",
    "default-user-settings-flow",
  ])
  slug = each.key
}

# Turns on https://auth.generalprogramming.org/device for every provider that allows
# the device code grant. It only asks for the code: what happens next is the
# authorization flow of the provider. With an implicit one, opening a link that
# somebody else sent approves their device, without a click. So a provider that
# allows the grant needs a flow that always asks, as in authentik/app-sugar.
resource "authentik_flow" "device_code" {
  slug           = "device-code"
  name           = "Device sign-in"
  title          = "Device sign-in"
  designation    = "stage_configuration"
  authentication = "require_authenticated"
}
