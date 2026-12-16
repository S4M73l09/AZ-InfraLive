# AZ-InfraLive

Infraestructura en Azure con entornos separados, automatización CI/CD, autenticacion OIDC.

## ¿Qué se ha conseguido?

infraLive es un proyecto práctico para aprender a definir y validar infraestructura de Azure mediante código y procesos automatizados.

En la fase se ha conseguido:  

- **Preparar la infraestructura como código:** los recursos necesarios describen en archivos que pueden revisarse y versionarse.

- **Automatizar las comprobaciones:** GitHub Actions revisa los cambios y genera una vista previa de lo que Terraform propone hacer.

- **Añadir controles de seguridad:** Se buscan posibles secretos, configuraciones de riesgo y errores en el código.

- **Separar la validación del despliegue:** staging permite probar los cambios sin crear ni eliminar los recursos de la aplicación en Azure.

- **Proteger el estado de Terraform:** La información que Terraform utiliza para gestionar la infraestructura se guarda en un backend remoto administrado por el proyecto Bootstrap.

- **Documentar el resultado:** Las capturas y videos muestran una ejecucion satisfactoria del workflow de staging.

> **Estado actual:** La validación de staging se ha completado correctamente.
> Esta fase no demuestra un despliegue en producción. AKS y el despliegue de producción
> se abordarán más adelante.

**Nota sobre seguridad:** Trivy, encargada de validar la seguridad y vulnerabilidades genera un informe informativo descargable; una validación en verde no significa necesariamente que no existan hallazgos. Se deja al usuario o al equipo el poder abordar de manera modular los diferentes cambios en el escaneo.

## Arquitectura actual

La infraestructura se separa en dos repositorios:

- `Azure-Bootstrap`
   - Gestiona recursos persistentes y críticos.
   - Es propietario del backend remoto de Terraform de InfraLive.
   - Gestiona el Storage Account, el contenedor y el state remoto.

- `Az-InfraLive`
   - Contiene la infraestructura de los entornos.
   - `staging` se utiliza únicamente para validación y planificación.
   - `main` será la rama autorizada para aplicar infraestructura real, incluyendo AKS.

### Backend remoto de InfraLive

Los backends de `staging` y `main` están separados, pero ambos utilizan el mismo
Storage Account persistente y son administrados por
`Azure-Bootstrap/60-infralive-state`:

| Entorno | Contenedor | State |
| --- | --- | --- |
| `staging` | `tfstate-staging` | `infra-staging.tfstate` |
| `prod` (`main`) | `tfstate-prod` | `infra-prod.tfstate` |

Recursos compartidos del backend:

```text
Resource Group:  rg-infralive-state
Storage Account: stinfralivest01
```

Bootstrap es el propietario real de los contenedores. InfraLive únicamente
consume cada backend desde su entorno correspondiente.

Backend de `staging`, definido en `Infra-staging-tf/backend.tf`:

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-infralive-state"
    storage_account_name = "stinfralivest01"
    container_name       = "tfstate-staging"
    key                  = "infra-staging.tfstate"
    use_azuread_auth     = true
    use_cli              = true
  }
}
```

Para `main`, el backend utiliza la misma configuración cambiando únicamente
`container_name` a `tfstate-prod` y `key` a `infra-prod.tfstate`.

El contenedor `tfstate-prod` fue creado mediante el workflow protegido de
Bootstrap. El Service Principal `oidc-infralive-main` dispone de
`Storage Blob Data Contributor` sobre el Storage Account para que GitHub Actions
pueda listar, leer y bloquear el state mediante OIDC.

### Terraform staging

Directorio:
```bash
Infra-staging-tf/
```

Usa modulo de red:
```bash
Infra-staging-tf/modules/network
```

Los archivos del modulo contienen:
```bash
main.tf
outputs.tf
variables.tf
```

Archivos principales:

`versions.tf`: versiones de Terraform y providers.
`providers.tf`: configuración de providers.
`backend.tf`: backend remoto.
`variables.tf`: variables.
`terraform.tfvars`: valores del entorno.
`main.tf`: recursos de infraestructura.

Terraform utiliza:

```bash
Terraform: 1.14.3
azurerm: 5.13.0
azapi: >= 1.12.0, < 2.0.0
```

### Politica de staging

La rama `staging` no aplica infraestructura.

Su objetivo es validar:

* Formato Terraform.
* Inicialización del backend.
* TFLint.
* Escaneo IaC con Trivy.
* Validación Terraform.
* Plan Terraform.
* Cambios destructivos o reemplazos.

El workflow de staging no ejecuta:

```text
terraform apply
terraform destroy
```

Los cambios se revisan mediante GitHub Actions y el plan generado.

### Autenticación Azure

GitHub Actions utiliza OIDC mediante `azure/login`:

```yaml
- name: Login to Azure using OIDC
  uses: azure/login@v3
  with:
    client-id: ${{ vars.AZ_APPID }}
    tenant-id: ${{ vars.AZ_TENANTID }}
    subscription-id: ${{ vars.AZ_SUBSCRIPTION_ID }}
```

El provider de Terraform necesita conocer explicitamente la suscripción:

```yaml
env:
  ARM_SUBSCRIPTION_ID: ${{ vars.AZ_SUBSCRIPTION_ID }}
```

OIDC proporciona la autenticación federada. `ARM_SUBSCRIPTION_ID` indica a Terraform la suscripción donde debe consultar los recursos.

### Identidades OIDC y permisos del backend

Cada entorno utiliza una identidad federada independiente para GitHub Actions.

#### Staging

- Service Principal: `oidc-infralive-staging`
- GitHub Environment: `staging`
- Subject federado:

```text
repo:S4M73l09/Az-InfraLive:environment:staging
```

La identidad dispone del rol:

```text
Storage Blob Data Contributor
```

Sobre el backend remoto:

```text
Resource Group: rg-infralive-state
Storage Account: stinfralivest01
Container: tfstate-staging
State: infra-staging.tfstate
```

Este permiso permite a Terraform listar blobs, leer el state y gestionar el bloqueo remoto.

#### Main / Prod

Se utiliza una identidad separada para el entorno de producción:

- Application: `oidc-infralive-main`
- GitHub Environment: `prod`
- Federated credential: `github-infralive-prod`
- Subject federado:

```text
repo:S4M73l09/Az-InfraLive:environment:prod
```

La identidad dispone de `Storage Blob Data Contributor` sobre el backend de
producción (`tfstate-prod`).

#### Variables de GitHub Environment

Cada entorno debe contener:

```text
AZ_APPID
AZ_TENANTID
AZ_SUBSCRIPTION_ID
AZ_OBJECT_ID
```

Diferencias:

- `AZ_APPID`: client ID utilizado por `azure/login`.
- `AZ_TENANTID`: tenant de Microsoft Entra ID.
- `AZ_SUBSCRIPTION_ID`: suscripción de Azure.
- `AZ_OBJECT_ID`: object ID del Service Principal, útil para asignaciones RBAC.

No se utilizan client secrets. La autenticación se realiza mediante OIDC y credenciales federadas.

## Workflows

### Validación de staging

Archivo:
```text
.github/workflows/staging.yml
```

Ejecuta:

```text
Checkout
Azure OIDC login
Terraform fmt
Terraform init
TFLint
Trivy
Terraform validate
Terraform plan
Guardrails contra delete/replace
Upload del plan
```

#### Video y Capturas mostrando la validacion pasada correctamente.

* `Capturas del summary`.
![Muestra del summary del workflow](Images-Videos/Images/Capture-summary-staging.png)

* `Captura del entorno correctamente validado`.  
![Muestra del entorno validado](Images-Videos/Images/Capture-environment-staging.png)


#### Video mostrando los jobs y validacion en curso del workflow.  


https://github.com/user-attachments/assets/ffd55584-9184-40ce-a06f-65d9d7dba957



La grabación muestra la validación del workflow de staging.


### Validación de Pull Requests

Archivo:

```text
.github/workflows/pr-staging-main.yml
```

Valida cambios dirigidos a `staging` y `main`.

Incluye:

* Terraform fmt.  
* Terraform init.  
* TFLint.  
* Gitleaks.  
* Trivy.  
* Terraform validate.  
* Terraform plan.  
* Guardrails destructivos.  

### Practicas DevSecOps

Este archivo contiene los pasos DevSecOps necesarios y permiten reutilizarlo en los worflows necesarios sin necesidad de añadirlos a mano.

Los steps alojan el sha commit de las herramientas en `Gitleaks` y `Trivy`. Ademas `Trivy` fija el binario de la version usada.

Archivo:

```text
.github/actions/devsecops/action.yml
```

Añade y reutiliza la capa de seguridad de manera modular a workflows necesarios:

Incluye:

+ GitLeaks
+ Terraform format
+ Trivy
+ Checkov
+ TFLint

* `trivy`: Se realiza un análisis informatico de IaC. Sus hallazgos no bloquean la validación y se publican como artifact descargable durante siete dias. Una ejecución en verde no implica ausencia de hallazgos de seguridad.

## Verificación del backend

Comprobar la cuenta de almacenamiento:

```bash
az storage account show \
  --name stinfralivest01 \
  --resource-group rg-infralive-state \
  --query "{name:name,resourceGroup:resourceGroup,location:primaryLocation}" \
  --output table
```

Comprobar los contenedores:

```bash
az storage container show \
  --name tfstate-staging \
  --account-name stinfralivest01 \
  --auth-mode login \
  --output table

az storage container show \
  --name tfstate-prod \
  --account-name stinfralivest01 \
  --auth-mode login \
  --output table
```

Comprobar los states:

```bash
az storage blob list \
  --account-name stinfralivest01 \
  --container-name tfstate-staging \
  --auth-mode login \
  --num-results 1 \
  --output table

az storage blob list \
  --account-name stinfralivest01 \
  --container-name tfstate-prod \
  --auth-mode login \
  --num-results 1 \
  --output table
```

States esperados:

```text
infra-staging.tfstate
infra-prod.tfstate
```

## Flujo previsto para `main` / `prod`

El flujo de `staging` es exclusivamente de validación: ejecuta controles y
`terraform plan`, pero no aplica ni destruye recursos. La aplicación real en
`main`/`prod`, la verificación de AKS, la captura de evidencia y la destrucción
posterior son pasos previstos, todavía no implementados. La configuración
`Infra-main-tf/` aún no está creada.

```text
Cambios en una rama de trabajo
      ↓
Pull Request hacia staging
      ↓
Validación staging: fmt + lint + seguridad + validate
      ↓
terraform plan
      ↓
Revisión del plan de staging (sin apply)
      ↓
Pull Request hacia main y validación del PR
      ↓
Merge a main
      ↓
Aprobación del entorno protegido prod
      ↓
terraform apply desde Infra-main-tf/ (previsto; exclusivo de main/prod)
      ↓
Verificación de AKS (prevista)
      ↓
Captura para documentación (prevista)
      ↓
terraform destroy (previsto; exclusivo de main/prod)
```

La infraestructura de staging sirve para validar la configuración sin mantener
recursos desplegados permanentemente. La creación real de AKS se reservará para
`main`/`prod` cuando se implemente esa configuración y su workflow.

## Estado actual (staging)

- Uso: validación y planificación; no se ejecutan `terraform apply` ni `terraform destroy`.
- Resource Group: `rg-infraLive-staging`
- Backend de estado Terraform:
  - Storage Account: `stinfralivest01`
  - Container: `tfstate-staging`
  - Configuración: `Infra-staging-tf/backend.tf`
- OIDC (staging): app dedicada con subject
  - `repo:S4M73l09/Az-InfraLive:environment:staging`
- El último `terraform state list` no mostró recursos gestionados en el state de staging.
- El último plan revisado propuso 11 recursos por crear, 0 cambios y 0 destrucciones; es una vista previa y no se aplicó.
- La VNet, subnet, zona DNS, Container Apps y ACR descritos abajo son recursos declarados/planificados, no un inventario de recursos aplicados desde staging.

## Estructura del repositorio

- `Infra-staging-tf/`
  - `modules/`: Modulo de red para los recursos de Terraform
    - `network/`
       - `main.tf`: recursos del modulo
       - `outputs.tf`: Salida de los recursos del modulo
       - `variables.tf`: Variables usadas para el modulo
  - `versions.tf`: versión de Terraform/providers
  - `providers.tf`: configuración providers
  - `variables.tf`: variables
  - `main.tf`: recursos
  - `terraform.tfvars`: valores de entorno
- `Custom-roles/`
  - `role-infralive.tpl.json`: definición de rol custom
- `app/`
  - `Dockerfile`: build Astro + runtime Nginx
- `site/`
  - `src/layouts/`: layout base
  - `src/components/`: componentes reutilizables
  - `src/data/catalog.ts`: catálogo centralizado de proyectos/labs
  - `src/pages/index.astro`: hub principal
  - `src/pages/proyectos.astro`: listado de proyectos
  - `src/pages/labs/index.astro`: listado de laboratorios
  - `src/pages/labs/infra.astro`: guía técnica de InfraLive Staging
  - `src/styles/main.css`: estilos globales

## Terraform (staging)

Archivo principal: `Infra-staging-tf/main.tf`

### Recursos declarados y planificados

- VNet: `vnet-infralive-staging` (`10.20.0.0/16`)
- Subnets:
  - `snet-cae` (`10.20.2.0/24`)
- Log Analytics: Esta declarado, pero su uso no esta vigente.
- Container Apps:
  - Environment: `cae-infralive-staging`
  - App Nginx privada (ingress interno)
  - Escalado HTTP/KEDA vía `azapi`
- ACR: `infraliveacr`
- Identidad administrada independiente: `id-containerapp-acr-staging`, prevista
  para que la aplicación obtenga imágenes del ACR mediante el rol `AcrPull`.
- ACR Task:
  - Recurso: `azurerm_container_registry_task.nginx_build`
  - Contexto Git: `${var.repo_url}#refs/heads/${var.repo_branch}`
  - Token: `var.repo_token` (solo CI)
- Prometheus/Grafana: bloques comentados para habilitación futura

### Outputs

- `nginx_fqdn`
- `containerapps_env_subnet_id`
- `containerapps_env_internal_lb`
- `acr_login_server`

### Variables clave

- `enable_acr_task`
  - `false` por defecto  
  - `true` en CI para incuirla en la validación y el plan.
- `repo_token`
  - `default = ""`
  - en CI se inyecta con `TF_VAR_repo_token` desde `secrets.REPO_PAT`

### Providers

- `azurerm` `5.13.0`
- `azapi`

## CI/CD

### Workflow principal

Archivo: `.github/workflows/staging.yml`

- Dispara en `staging` o manual (`workflow_dispatch`)
- Login OIDC a Azure
- `fmt`, `init`, `tflint`, `trivy`, `validate`, `plan`
- La ejecución manual permite seleccionar `enable_container_app`; en un push
  a staging se utiliza `true`.
- Artifact de plan (`plan.out`) y summary en workflow
- Guardrails destructivos:
  - bloquea `delete` por defecto
  - bloquea `replace` por defecto
  - bypass manual con:
    - `allow_destroy=true`
    - `allow_replace=true`

#### Validación por fases

```text
enable_container_app = false → plan de infraestructura base, sin aplicación
enable_container_app = true  → plan que incluye la Container App y su escalado
```

La identidad administrada y la asignación `AcrPull` se declaran en ambas fases,
para poder preparar el acceso al ACR antes de crear la aplicación. La identidad
de GitHub Actions mediante OIDC es distinta de la identidad usada por la app.
Los tests con mocks contemplan ambas opciones; staging no aplica recursos ni
publica imágenes mediante este workflow.

**Pendiente de verificar:** la referencia al principal de la identidad en el
rol debe corregirse y los tests y el workflow deben volver a ejecutarse. En un
despliegue real, pasar a `false` después de crear la aplicación podría proponer
su eliminación; revisar siempre el plan. También deben comprobarse los permisos
de la identidad que ejecuta Terraform para crear asignaciones de roles.

### Workflow PR

Archivo: `.github/workflows/pr-staging-main.yml`

- Checks en PR para `staging/main`
- Incluye `tflint`, `gitleaks`, `trivy`
- Summary con conteo `+ ~ - ↻`
- Guardrails por labels:
  - `allow-destroy`
  - `allow-replace`
- Variables para ACR Task en CI:
  - `TF_VAR_enable_acr_task: "true"`
  - `TF_VAR_repo_token: ${{ secrets.REPO_PAT }}`

### Workflow de imagen

Archivo: `.github/workflows/build-image-staging.yml`

- Se ejecuta únicamente de forma manual mediante `workflow_dispatch`; no se activa automáticamente al terminar `InfraLive Staging`.
- Utiliza el entorno `staging` y lanza una tarea de build en ACR con:
  - `az acr task run --registry ... --name ...`
- No hace `docker build/push` en el runner
- Este workflow construye la imagen en ACR; no aplica Terraform ni despliega la infraestructura de producción.

La validación de staging y el despliegue futuro en `main`/`prod` son fases
separadas; el workflow de aplicación de producción todavía está pendiente.

## Metodología

- GitOps: infraestructura declarada en Git y aplicación vía pipelines
- GitSecOps: escaneos de secretos/IaC + controles de cambio destructivo
- Trazabilidad: plan artifacts, summaries y run logs

## Web (Astro)

### Estructura de navegación

- `/`: hub principal
- `/proyectos`: listado de proyectos
- `/labs`: listado de laboratorios
- `/labs/infra`: guía técnica del laboratorio actual

### Diseño y escalabilidad de contenido

- Listados renderizados desde `site/src/data/catalog.ts`
- Componentes reutilizables:
  - `SelectorList`
  - `LaunchNavigationScript`
- Animación visual tipo "launch" al seleccionar tarjetas/listas
- Se puede añadir contenido nuevo sin rehacer diseño (actualizando catálogo + nuevas rutas cuando aplique)

## Desarrollo local (Staging validacion -> main prod)

### Trabajo local con Git worktrees: staging y prod

La misma forma de trabajo se utiliza para ambos entornos: cada rama tiene su
propia carpeta, mientras que un repositorio bare almacena los metadatos Git
compartidos. Esto permite trabajar en paralelo sin cambiar de rama ni apartar
los cambios pendientes del otro entorno.

```text
Az-InfraLive/
├── .bare/      # Historial, referencias y remotos compartidos
├── staging/    # Rama staging: validación y planificación
└── prod/       # Rama main: preparación del despliegue de producción
```

Esta estructura es local; no son carpetas nuevas dentro del repositorio remoto.
Cada worktree conserva su propio índice y sus cambios locales. Desde `staging/`
o `prod/`, `git add`, `git commit` y `git push` funcionan normalmente sobre la
rama correspondiente. Antes de ejecutarlos, comprobar `git status --short --branch`.
Un push puede activar los workflows configurados para esa rama.

Desde la carpeta contenedora `Az-InfraLive/`, comprobar ambos entornos con:

```bash
git --git-dir=.bare worktree list
git -C staging status --short --branch
git -C prod status --short --branch
```

No trabajar directamente dentro de `.bare/` ni borrar sus metadatos: ambos
worktrees dependen de ellos. Para mover un worktree, utilizar `git worktree move`;
si se mueve el repositorio compartido, reparar los enlaces con `git worktree repair`.

Los worktrees no aíslan la sesión de Azure CLI ni seleccionan automáticamente el
backend de Terraform. Antes de operar, comprobar la identidad, suscripción,
directorio Terraform y backend del entorno correspondiente. La organización local
no cambia la URL remota ni las identidades OIDC de GitHub. Trabajar en `prod/`
tampoco despliega por sí solo: la aplicación de infraestructura sigue reservada
al workflow protegido de producción.

### Terraform

```bash
cd Infra-staging-tf
terraform init
terraform plan
```

No ejecutar `terraform apply` desde `Infra-staging-tf`: esta configuración se
usa para validar y generar planes. El apply de producción se hará desde
`Infra-main-tf/` mediante el workflow protegido cuando esa infraestructura esté
implementada.

### Astro

```bash
cd site
npm install
npm run dev
```

- `npm install`: instala dependencias
- `npm run dev`: servidor local con recarga en caliente

```bash
npm run build
```

- `npm run build`: genera `site/dist` para servir con Nginx

## Notas operativas

- Si cambias permisos del rol custom:

```bash
sed "s|__SUBSCRIPTION_ID__|<SUBSCRIPTION_ID>|g" \
  Custom-roles/role-infralive.tpl.json \
  > Custom-roles/role-infralive.rendered.json
az role definition update --role-definition Custom-roles/role-infralive.rendered.json
```

- Para ACR Task, el rol custom debe incluir permisos `Microsoft.ContainerRegistry/*`
- Plan local sin token: funciona porque `enable_acr_task=false` por defecto

## Runbook rápido (guard delete/replace)

- No usar bypass por defecto
- Revisar primero diff de plan y summary
- Usar bypass solo con justificación y revisión

### En `staging.yml` (manual)

- `allow_destroy=true` solo para deletes esperados
- `allow_replace=true` solo para replaces esperados

### En `pr-staging.yml` (PR)

- Label `allow-destroy` para habilitar deletes
- Label `allow-replace` para habilitar replaces
- Retirar labels al cerrar/mergear la PR

### Checklist de aprobación

- cambio documentado
- impacto identificado
- rollback definido
- revisión por otra persona
