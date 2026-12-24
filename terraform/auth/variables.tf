# All secrets are managed in Vault; nothing here is sensitive.

variable "openviking_machines" {
  description = "Machines allowed to mint OpenViking tokens. Opt-in: add a hostname to grant access, remove it to revoke."
  type        = set(string)
  default     = []

  validation {
    condition     = alltrue([for name in var.openviking_machines : can(regex("^[a-z0-9][a-z0-9-]*$", name))])
    error_message = "Machine names must be lowercase hostnames."
  }
}
