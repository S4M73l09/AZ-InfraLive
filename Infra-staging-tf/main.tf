data "azurerm_resource_group" "staging" {
  name = var.resource_group_name
}

moved {
  from = azurerm_virtual_network.staging
  to   = module.network.azurerm_virtual_network.general
}

moved {
  from = azurerm_subnet.cae
  to   = module.network.azurerm_subnet.cae
}

moved {
  from = azurerm_private_dns_zone.containerapps
  to   = module.network.azurerm_private_dns_zone.containerapps
}

moved {
  from = azurerm_private_dns_zone_virtual_network_link.containerapps
  to   = module.network.azurerm_private_dns_zone_virtual_network_link.containerapps
}

module "network" {
  source = "./modules/network"

  resource_group_name = data.azurerm_resource_group.staging.name
  location            = var.location
  vnet_name           = var.vnet_name
  vnet_cidr           = var.vnet_cidr
  cae_subnet_name     = var.cae_subnet_name
  cae_subnet_cidr     = var.cae_subnet_cidr
}

resource "azurerm_log_analytics_workspace" "staging" {
  name                = var.log_analytics_name
  location            = var.location
  resource_group_name = data.azurerm_resource_group.staging.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
}

resource "azurerm_container_app_environment" "staging" {
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  name                           = var.containerapps_env_name
  location                       = var.location
  resource_group_name            = data.azurerm_resource_group.staging.name
  infrastructure_subnet_id       = module.network.cae_subnet_id
  internal_load_balancer_enabled = true
}

resource "azurerm_private_dns_a_record" "containerapps_env" {
  name                = "${var.containerapps_env_name}.${var.location}"
  private_dns_zone_id = module.network.containerapps_dns_zone_id
  ttl                 = 300
  records             = [azurerm_container_app_environment.staging.static_ip_address]
}

resource "azurerm_user_assigned_identity" "containerapp_acr" {
  name                = "id-containerapp-acr-staging"
  resource_group_name = data.azurerm_resource_group.staging.name
  location            = var.location
}

# Container App privada de staging; consume imagen desde ACR via identidad administrada.
resource "azurerm_container_app" "nginx" {
  count                        = var.enable_container_app ? 1 : 0
  name                         = var.containerapp_name
  resource_group_name          = data.azurerm_resource_group.staging.name
  container_app_environment_id = azurerm_container_app_environment.staging.id
  depends_on                   = [azurerm_role_assignment.acr_pull_containerapp]
  revision_mode                = "Single"

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.containerapp_acr.id]
  }

  registry {
    server   = azurerm_container_registry.staging.login_server
    identity = azurerm_user_assigned_identity.containerapp_acr.id
  }

  ingress {
    external_enabled = false
    target_port      = 80
    transport        = "auto"

    traffic_weight {
      percentage      = 100
      latest_revision = true
    }
  }

  template {
    min_replicas = 0
    max_replicas = 2

    container {
      name   = "nginx"
      image  = "${azurerm_container_registry.staging.login_server}/${var.image_name}:${var.image_tag}"
      cpu    = 0.5
      memory = "1Gi"
    }

  }
}

# Escalado HTTP/KEDA aplicado con AzAPI para cubrir capacidades no expuestas totalmente en azurerm.
resource "azapi_update_resource" "nginx_scale" {
  count       = var.enable_container_app ? 1 : 0
  type        = "Microsoft.App/containerApps@2023-05-01"
  resource_id = azurerm_container_app.nginx[0].id

  body = jsonencode({
    properties = {
      template = {
        scale = {
          rules = [
            {
              name = "http"
              http = {
                metadata = {
                  concurrentRequests = "20"
                }
              }
            }
          ]
        }
      }
    }
  })

  depends_on = [azurerm_container_app.nginx]
}

# ACR publico con autenticación para almacenar imagenes de staging usadas por la Container App.
resource "azurerm_container_registry" "staging" {
  #checkov:skip=CKV_AZURE_139:exige deshabilitar el acceso publico al ACR, debido a como esta gestionado, limitaria el uso de Actions. Se skipea.
  #checkov:skip=CKV_AZURE_165:Staging es de una sola región; no requiere replicación geográfica.
  #checkov:skip=CKV_AZURE_237:Los endpoints dedicados quedan fuera del alcance de esta práctica.
  #checkov:skip=CKV_AZURE_233:Azure habilita por regiones compatibles y para todos los tiers; Checkov puede no reflejar ese comportamiento.
  #checkov:skip=CKV_AZURE_166:Excluir escaneo para trabajo futuro, hasta que exista un flujo de escaneo y promoción de imágenes verificadas.
  #checkov:skip=CKV_AZURE_163:Pendiente para trabajo futuro. Añade escaneo de vulnerabilidades.
  #checkov:skip=CKV_AZURE_167:Pendiente de retomar. Actualmente solo usado en tiers premium.
  #checkov:skip=CKV_AZURE_164:Exluido por que sera retirado en 2028.

  name                          = var.acr_name
  resource_group_name           = data.azurerm_resource_group.staging.name
  location                      = var.location
  sku                           = var.acr_sku
  admin_enabled                 = false
  public_network_access_enabled = true
}

# Permite a la identidad de la Container App descargar imagenes desde ACR.
resource "azurerm_role_assignment" "acr_pull_containerapp" {
  scope                = azurerm_container_registry.staging.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.containerapp_acr.principal_id
}

# resource "azurerm_monitor_workspace" "staging" {
#  name                = var.monitor_workspace_name
#  location            = var.location
#  resource_group_name = data.azurerm_resource_group.staging.name
#}

# resource "azurerm_dashboard_grafana" "staging" {
#  name                  = var.grafana_name
#  resource_group_name   = data.azurerm_resource_group.staging.name
#  location              = var.location
#  api_key_enabled       = true
#  grafana_major_version = 11
#}

resource "azurerm_container_registry_task" "nginx_build" {
  count                 = var.enable_acr_task ? 1 : 0
  name                  = "acr-task-nginx-staging"
  container_registry_id = azurerm_container_registry.staging.id

  lifecycle {
    precondition {
      condition     = length(trimspace(var.repo_token)) > 0
      error_message = "repo_token is required when enable_acr_task=true."
    }
  }

  platform {
    os           = "Linux"
    architecture = "amd64"
  }

  identity {
    type = "SystemAssigned"
  }

  docker_step {
    dockerfile_path      = "app/Dockerfile"
    context_path         = "${var.repo_url}#refs/heads/${var.repo_branch}"
    context_access_token = var.repo_token
    image_names = [
      "${azurerm_container_registry.staging.login_server}/${var.image_name}:${var.image_tag}"
    ]
  }
}

# Outputs de Terraform

output "nginx_fqdn" {
  description = "Container App FQDN interno (ingress privado)."
  value       = var.enable_container_app ? azurerm_container_app.nginx[0].ingress[0].fqdn : null
}

# output "grafana_endpoint" {
#  description = "Azure Managed Grafana endpoint."
#  value       = azurerm_dashboard_grafana.staging.endpoint
#}

output "containerapps_env_subnet_id" {
  description = "Subnet ID used by Container Apps Environment."
  value       = module.network.cae_subnet_id
}

output "containerapps_env_internal_lb" {
  description = "Container Apps Environment internal LB enabled."
  value       = azurerm_container_app_environment.staging.internal_load_balancer_enabled
}

output "acr_login_server" {
  description = "ACR login server."
  value       = azurerm_container_registry.staging.login_server
}
