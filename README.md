<h1 align="center"> Az-InfraLive </h1> 

<p align="center">
  <img
    src="https://img.shields.io/badge/protected%20by-gitleaks-green"
    alt="Protected by GitLeaks"
  >
  <img
    src="https://img.shields.io/badge/IaC%20scan-Trivy-blue"
    alt="IaC scan with Trivy"
  >
</p>

En esta rama `main` está destinada a la infraestructura de produccion de InfraLive.

`Staging`: Se encarga de la creacion, validacion y pruebas de la infraestructura.

`main`: Se encarga del despliegue utilizando las mejores practicas de seguridad y escalabilidad.

Dicha infraestructura muestra el uso de los recursos, su despliegue, su monitorizacion y la eliminacion de los recursos. Esto demuestra el flujo completo.

Todas las pruebas de infraestructura se hacen utilizando Azure como provider principal.

---

<h1 align="center"> Estado y seguridad </h1>

<h2 align="center"> Staging </h2>

<p align="center">
  <a href="https://github.com/S4M73l09/AZ-InfraLive/actions/workflows/staging.yml">
    <img
      src="https://github.com/S4M73l09/AZ-InfraLive/actions/workflows/staging.yml/badge.svg?branch=staging"
      alt="Staging CI"
    >
  <a href="https://github.com/S4M73l09/AZ-InfraLive/actions/workflows/terraform-tests.yml">
    <img
      src="https://github.com/S4M73l09/AZ-InfraLive/actions/workflows/terraform-tests.yml/badge.svg?branch=staging"
      alt="Terraform test mock workflow"
    >
  </a>
</p>

<h2 align="center"> Production </h2>

<p align="center">
  <a href="https://github.com/S4M73l09/AZ-InfraLive/actions/workflows/plan-prod.yml">
    <img
      src="https://github.com/S4M73l09/AZ-InfraLive/actions/workflows/plan-prod.yml/badge.svg?branch=main"
      alt="ProdCI/CD Workflow"
    >
  </a>
</p>


---

<h1 align="center"> Producción: estado actual </h2>

El flujo de producción todavía está en construcción: faltan la configuración
`Infra-main-tf/` y la verificación completa del workflow.
La validación de staging no implica que la infraestructura de producción se haya
desplegado ni garantiza que un futuro `apply` vaya a completarse sin errores.

<h2 align="center"> Plan y aplicación de Terraform </h2>

El borrador `.github/workflows/plan-prod.yml` se activa en `main` mediante
`push` en rutas configuradas o manualmente con `workflow_dispatch`:

```text
prod-validation   → Aprobación inicial
        ↓
prod / plan       → OIDC → DevSecOps → init → validate → plan
        ↓
Guardrails        → Bloquean eliminaciones y reemplazos
        ↓
Plan con cambios  → Empaquetar contexto → cifrar con age → artifact
        ↓
prod-apply        → Aprobación → descargar → descifrar → terraform apply
```

Si el plan no contiene cambios, el job `apply` se omite. El artifact cifrado
tiene una retención de un día; si caduca antes de la aprobación, deberá
generarse un nuevo plan. La concurrencia está configurada para no cancelar
una ejecución en curso, pero no garantiza una cola ilimitada.

### Protección del plan

Los planes de Terraform pueden contener datos sensibles, incluso valores que
aparecen ocultos en los logs. En particular, la configuración prevista para
ACR Task utiliza un token de acceso al repositorio, que podría quedar tanto en
el plan como en el state. Ambos deben tratarse como información sensible.

El workflow está preparado para cifrar con `age` el contexto de Terraform antes
de subirlo y reservar la clave privada para `prod-apply`. El cifrado y la
restauración entre jobs aún deben corregirse y probarse. Una retención corta no
sustituye el control de acceso; no guardar claves privadas, tokens ni planes en
Git. Los archivos temporales del runner, el state y los logs requieren también
protección.

### Preparación de claves con age

`age` es una herramienta de cifrado de archivos. En este diseño, el job de
plan usará una **clave pública** para cifrar; el job de apply necesitará la
**clave privada correspondiente** para descifrar después de la aprobación.
Un hash permite comprobar integridad, pero no sustituye al cifrado.

Los siguientes comandos documentan la preparación realizada en Fedora. Se
ejecutan con el usuario local, no crean recursos en Azure y no deben repetirse
para cada workflow: generar una clave nueva produce una identidad diferente.

Comprobar instalación y versión:

```bash
command -v age
command -v age-keygen
age --version
```

Crear una carpeta privada fuera de los worktrees y generar la identidad:

```bash
mkdir -m 700 "$HOME/.config/infralive-keys"
(
  umask 077
  age-keygen -o "$HOME/.config/infralive-keys/prod-plan.age.key"
)
```

Si la carpeta o el archivo ya existen, detenerse y revisar antes de continuar;
no borrar ni reemplazar claves existentes. La identidad privada se conserva
fuera del repositorio. Mantener una copia de recuperación protegida: si se
pierde la clave privada, los archivos cifrados para ella no podrán descifrarse.

Desde el worktree de `prod`, exportar únicamente la clave pública:

```bash
mkdir .github/keys
age-keygen -y \
  -o .github/keys/prod-plan.age.pub \
  "$HOME/.config/infralive-keys/prod-plan.age.key"
```

No sobrescribir un archivo existente sin revisarlo. El archivo público puede
versionarse, pero su sustitución debe pasar por revisión: determina quién podrá
descifrar los nuevos planes. La línea completa de la identidad privada, incluido
su prefijo, se ha guardado como secret `AGE_PRIVATE_KEY` del environment protegido
`prod-apply`; no debe imprimirse en logs, enviarse por chat ni subirse al repo.

Antes de usar `age` en CI hay que comprobar una versión compatible entre la
generación y el runner, y revisar su procedencia y avisos de seguridad. El
cifrado del artifact no protege automáticamente el state remoto, los logs ni
otros archivos que pudieran contener información sensible.

---


<h1 align="center"> Autenticación OIDC y environments </h2>

GitHub Actions utiliza OIDC para obtener credenciales temporales de Azure. La
aplicación de producción `oidc-infralive-main` dispone de credenciales
federadas diferenciadas para los environments `prod` y `prod-apply`.

Se ha añadido la credencial de `prod-apply` porque el subject OIDC identifica el
environment utilizado por el job: el subject de `prod` no coincide con el de
`prod-apply`. Ambos subjects confían en la **misma aplicación e identidad de
Azure**; no son dos service principals independientes ni tienen roles de Azure
separados por el mero hecho de usar environments distintos.

Según la configuración realizada en GitHub, `prod-apply` dispone de protecciones
y de las variables necesarias para el job de aplicación. Su aprobación,
restricción de ramas, variables y secretos deben comprobarse antes del primer
uso: los valores de un environment no se heredan automáticamente de otro.

La nueva credencial federada permite autenticar esa identidad desde el contexto
autorizado, pero no concede ni verifica por sí sola roles RBAC. Los permisos de
Azure y del backend remoto deben revisarse antes de ejecutar el plan o apply.

## Siguientes pasos

- Incorporar la configuración y los módulos de `Infra-main-tf/`, con el backend
  de producción administrado por Bootstrap.
- Añadido composite `DevSecOps`, queda verificar el workflow completo.
- Verificar la revisión del plan, la restauración del contexto y el flujo de
  aprobación antes de desplegar.
- Revisar costes y planificar la limpieza posterior de recursos de demostración.
