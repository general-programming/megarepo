# All secrets are managed in Vault; nothing here is sensitive.

variable "openviking_machines" {
  description = "Machines allowed to mint OpenViking tokens. Opt-in: add a label to grant access, remove it to revoke. A label need not be the hostname."
  type        = set(string)
  default     = ["10gbps", "desktop", "laptop"]

  validation {
    condition     = alltrue([for name in var.openviking_machines : can(regex("^[a-z0-9][a-z0-9-]*$", name))])
    error_message = "Machine labels may only contain lowercase letters, digits and dashes."
  }
}
