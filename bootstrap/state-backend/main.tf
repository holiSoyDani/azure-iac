resource "azurerm_resource_group" "this" {
  name     = "${local.resource_name_prefix}-rg-admin"
  location = var.location
}

# resource "azurerm_storage_account" "this" {
#   name                     = replace(lower("${local.resource_name_prefix}-tfstate"), "-", "")
#   resource_group_name      = azurerm_resource_group.this.name
#   location                 = azurerm_resource_group.this.location
#   account_tier             = "Standard"
#   account_replication_type = "ZRS"

#   min_tls_version                 = "TLS1_2"
#   https_traffic_only_enabled      = true
#   allow_nested_items_to_be_public = false
#   shared_access_key_enabled       = false

#   blob_properties {
#     versioning_enabled = true

#     delete_retention_policy {
#       days = 30
#     }

#     container_delete_retention_policy {
#       days = 30
#     }
#   }
#   depends_on = [azurerm_resource_group.this]
# }

# resource "azurerm_storage_container" "this" {
#   name                  = "tfstate"
#   storage_account_id    = azurerm_storage_account.this.id
#   container_access_type = "private"

#   depends_on = [azurerm_storage_account.this]
# }