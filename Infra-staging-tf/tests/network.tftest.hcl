# Sustituye el provider real por uno simulado durante este test.
mock_provider "azurerm" {}

run "comprueba_red_y_subnet" {
  # Genera un plan de prueba; no ejecuta un apply.
  command = plan

  # Prueba únicamente este módulo, no toda la infraestructura raíz.
  module {
    source = "./modules/network"
  }


  variables {
    resource_group_name = "rg-test"
    location            = "westeurope"
    vnet_name           = "vnet-test"
    vnet_cidr           = ["10.20.0.0/16"]
    cae_subnet_name     = "snet-cae-test"
    cae_subnet_cidr     = ["10.20.2.0/24"]
  }


  assert {
    condition      = azurerm_virtual_network.general.name == "vnet-test"
    error_message  = "La red virtual no tiene el nombre esperado."
  }


  assert {
    condition      = azurerm_subnet.cae.address_prefixes == tolist(["10.20.2.0/24"])
    error_message  = "La subnet no tiene el rango esperado."
  }


  assert {
    condition      = azurerm_private_dns_zone.containerapps.name == "privatelink.azurecontainerapps.io"
    error_message  = "la zona DNS privada no tiene el nombre esperado."
  }
}

