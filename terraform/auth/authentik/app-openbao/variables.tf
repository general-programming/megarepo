variable "allowed_groups" {
  description = "authentik group UUIDs that may open the application, by name."
  type        = map(string)
}

variable "launch_url" {
  type = string
}

variable "redirect_uris" {
  type = list(string)
}
