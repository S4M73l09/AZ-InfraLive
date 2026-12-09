# Sustituye el provider AzureRM por uno simulado.
mock_provider "azurerm" {}


# Sustituye tambien AzAPI: no debe llamar a Azure.
mock_provider "azapi" {}


run "configuracion_base_staging" {
  command = plan

  variables {
    enable_acr_task = false
    repo_token      = ""
  }


  assert {
    condition     = azurerm_container_registry.staging.admin_enabled == false
    error_message = "El acceso administrativo de ACR debe estar deshabilitado."
  }

  assert {
    condition     = azurerm_container_registry.staging.public_network_access_enabled == true
    error_message = "El acceso público de ACR debe coincidir con la decision actual del proyecto."
  }

  assert {
    condition     = azurerm_container_app_environment.staging.internal_load_balancer_enabled == true
    error_message = "El entorno de Container Apps debe utilizar un balanceador interno."
  }

  assert {
    condition     = azurerm_container_app.nginx.revision_mode == "Single"
    error_message = "La aplicación debe utilizar el modo de revisión Single."
  }

  assert {
    condition     = azurerm_role_assignment.acr_pull_containerapp.role_definition_name == "AcrPull"
    error_message = "La identidad de la aplicación debe tener asignado el rol AcrPull."
  }

  assert {
    condition     = length(azurerm_container_registry_task.nginx_build) == 0
    error_message = "La ACR Task no debe declararse cuando está deshabilitada."
  }
}