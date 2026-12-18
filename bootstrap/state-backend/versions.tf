terraform {
  required_version = ">=  1.9.1"
  required_providers {
    azurerm = "~>5.14"
    azuread = "~>3.8"
  }

}
provider "azurerm" {
  features {}
  subscription_id    = var.subscription_id
  tenant_id          = var.tenant_id
#   client_id          = local.env_content["AZ_CLIENT_ID"]
#   client_secret      = local.env_content["AZ_CLIENT_SECRET"]
  # skip_provider_registration = true
}


provider "azuread" {
#   client_id          = local.env_content["AZ_CLIENT_ID"]
#   client_secret      = local.env_content["AZ_CLIENT_SECRET"]
  tenant_id     = var.tenant_id
}