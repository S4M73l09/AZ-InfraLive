# Pruebas de Terraform con mocks

Esta carpeta contiene pruebas para comprobar la configuración de Terraform sin crear infraestructura real en Azure.

El objetivo es detectar errores en los valores y relaciones definidos en los módulos antes de plantear un despliegue. Estas pruebas complementan a `terraform validate`, `terraform plan` y los análisis de seguridad.

## ¿Qué es un mock?

Un **mock** es una simulación de un componente real. En estas pruebas, sustituimos un provider de Terraform por una versión simulada:


```text
Sin mock:
Terraform -> provider Azure -> API de Azure


Con mock:
Terraform -> provider Azure simulado -> respuestas ficticias
```

Por ejemplo, un mock puede proporcionar un identificador ficticio para una red virtual sin solicitar a Azure que cree esa red.


## ¿Qué estamos probando?

La primera prueba se centra en el módulo de red de InfraLive. Comprueba, entre otras cosas:

- El nombre de la red virtual.
- El rango de direcciones de la subnet de Container Apps.
- El nombre de la zona DNS privada.

La prueba utiliza valores de ejemplo y comprueba que la configuración del módulo coincida con lo esperado.


> Las direcciones y nombres del test son datos de prueba. No implican que existan recursos en Azure.


## ¿Cómo funciona una prueba?

Los archivos de pruebas usan la extension `.tftest.hcl`. Una prueba contiene bloques como estos:


```hcl
# Sustituye el provider de Azure por una versión simulada.
mock_provider "azurerm" {}

run "comprueba_red_y_subnet" {
  # Genera un plan de prueba
  command = plan

  module {
    source = "./modules/network"
  }

  # Aquí se proporcionan los valores necesarios para el módulo.
  variables {
    # Valores de ejemplo
  }

  # Aquí se comprueba que el resultado sea el esperado.
  assert {
    condition     = true
    error_message = "La comprobación no se ha cumplido."
  }
}
```

Este fragmento es **ilustrativo**: la condición `true` no comprueba un recurso real. Las comprobaciones efectivas están en `network.tftest.hcl`.

Los elementos principales son:

- `mock_provider`: sustituye un provider por uno simulado.
- `run`: define una prueba.
- `command = plan`: indica que la prueba genera un plan.
- `module`: selecciona el módulo que se quiere probar.
- `variables`: proporciona los valores de entrada de la prueba.
- `assert`: comprueba una condición y muestra un mensaje si no se cumple.


## ¿Esto simula un despliegue completo?

No exactamente. Nos permite probar cómo se comporta la configuracion de Terraform con respuestas ficticias, pero **no reproduce por completo la API** de Azure ni garantiza que un despliegue real vaya a funcionar.

Por ejemplo, estas pruebas no confirman:

- Que haya cuota disponible en la subscripción.
- Que la identidad tenga todos los permisos necesarios.
- Que un nombre esté disponible en Azure.
- Que los recursos puedan comunicarse una vez desplegados.
- Que Azure acepte la creación de todos los recursos.

Un `terraform plan` exitoso tampoco garantiza que el `apply` vaya a tener éxito algunas comprobaciones solo pueden completarse durante la creación real.


## Seguridad de las pruebas

La prueba de red actual usa `command = plan` y simula el provider `azurerm`.
No está diseñada para crear recursos en Azure.


**Importante:** `terraform test` no es siempre inocuo. Otros tests pueden ser `command = apply` o providers reales y crear recursos. Antes de ejecutar un test nuevo, revisa qué módulo y providers utiliza.


Si en el futuro se prueba la configuración raíz de InfraLive, habrá que tener en tanto `azurerm` como `azapi` y asegurarse de que cualquier provider capaz de operar contra Azure esté correctamente simulado.


Terraform puede generar valores ficticios para atributos calculados. En algunos casos, como IDs o dominios, será necesario proporcionar valores de ejempl con un formato válido para que la prueba funcione.


## Ejecución mediante GitHub Actions

El workflow independiente de mocks se ejecuta manualmente:


1. Ir a **Actions** en el repositorio de GitHub.
2. Seleccionar **Terraform mock test**.
3. Pulsar **Run workflow**.
4. Seleccionar la rama `staging`.
5. Revisar el resultado y los logs de la ejecución.

El workflow prepara Terraform e inicializa la configuración sin configurar el backend remoto mediante `terraform init -backend=false`. Después ejecuta el test del módulo de red.

> Ejecutar el workflow de pruebas no aplica la infraestructura de staging.

## Formato del archivo de pruebas 


Los archivos de test también deben seguir el formato de Terraform. Desde `Infra-staging-tf/`, se puede comprobar sin modificar el archivo:


```bash
terraform fmt -check -diff tests/network.tftest.hcl
```

Para aplicar el formato:

```bash
terraform fmt tests/network.tftest.hcl
```

`terraform fmt` modifica únicamente el formato local; no ejecuta las pruebas ni despliega recursos.


## Alcance actual  

| Comprobación | Resultado que aporta |
| --- | --- |
| `terraform fmt` | Revisa el formato del código. |
| `terraform validate` | Revisa la validez de la configuración. |
| `terraform plan` | Muestra los cambios propuestos para un entorno. |
| Tests con mocks | Comprueban condiciones concretas con respuestas simuladas. |
| Apply real | Intenta crear o modificar recursos reales en Azure. |

Estas comprobaciones son complementarias: ninguna de las pruebas simuladas
sustituye completamente la verificación de un despliegue real.