# Guía: análisis de calidad automáticos con SonarQube Cloud y CodeScene

Con esta configuración, **cada tag que se sube a GitHub** dispara un pipeline que:

1. compila el proyecto, corre los tests y genera la cobertura,
2. analiza el código con **SonarQube Cloud** y espera el quality gate,
3. lanza un análisis de **CodeScene** y espera a que termine,
4. guarda todos los reportes como archivos adjuntos en un **Release** del tag.

Después, con un script, se bajan esos reportes a una carpeta del repo.

Sirve para cualquier lenguaje y cualquier repo de GitHub. Los commits sin tag no disparan nada: solo se analiza lo que se taggea.

> **Importante: subir el tag y bajar los reportes son dos pasos separados.**
> Entre uno y otro hay que **esperar a que el pipeline termine** en GitHub (pestaña *Actions*). Según el proyecto, tarda entre unos minutos y más de media hora.
> Si se intenta bajar los reportes antes, todavía no existen.

---

## 1. Requisitos obligatorios

Sin esto no funciona. Revisarlo antes de empezar.

### 1.1 Cuentas y accesos
- [ ] **Repo en GitHub**, con permiso para cambiar su configuración (*Settings*).
- [ ] **Cuenta en SonarQube Cloud** (sonarcloud.io), con una organización. El plan Free alcanza si se trabaja sobre la rama principal; los repos públicos se analizan sin límite de tamaño.
- [ ] **Cuenta en CodeScene** (codescene.io), con acceso al repo.

### 1.2 Herramientas en tu máquina
- [ ] `git`, con permiso para pushear al repo.
- [ ] **GitHub CLI (`gh`) instalado y autenticado.** Lo usa el script que baja los reportes. Que `git push` funcione no significa que `gh` esté autenticado: son sesiones distintas.
  ```bash
  gh auth login     # GitHub.com → SSH (o HTTPS) → Login with a web browser
  gh auth status    # tiene que decir "Logged in to github.com account <tu-usuario>"
  ```
- [ ] `jq`, solo si se van a bajar los reportes con `curl` en lugar de `gh` (sección 5.3).

### 1.3 Archivos que van en el repo

| Archivo | Ruta en el repo | ¿Hay que editarlo? |
|---|---|---|
| `calidad.yml` | `.github/workflows/calidad.yml` | No |
| `bajar-analisis.sh` | `scripts/bajar-analisis.sh` | No |
| `sonar-project.properties` | Raíz del repo | **Sí**: carpetas, exclusiones y cobertura del proyecto |
| `calidad-build.sh` | `scripts/calidad-build.sh` | **Sí**: cómo compilar y testear. Opcional: sin él, Sonar analiza el código sin compilar y sin cobertura |

Los dos scripts tienen que tener **permiso de ejecución guardado en git** (si no, aparece `Permiso denegado`):
```bash
chmod +x scripts/*.sh
git update-index --chmod=+x scripts/*.sh
```

### 1.4 Credenciales e ids que hay que cargar en GitHub

Se cargan en el repo en *Settings → Secrets and variables → Actions*.

| Nombre | Tipo | De dónde sale |
|---|---|---|
| `SONAR_TOKEN` | **Secret** | SonarQube Cloud → *My Account → Security → Generate Tokens*. Copialo al crearlo: después no se vuelve a mostrar |
| `CODESCENE_TOKEN` | **Secret** | CodeScene → página de API tokens de tu cuenta |
| `SONAR_ORG` | Variable | Key de la organización, en la URL: `sonarcloud.io/organizations/<org>` |
| `SONAR_PROJECT_KEY` | Variable | La elegís al crear el proyecto en Sonar. Si ya existe, está en la URL: `sonarcloud.io/project/overview?id=<key>` |
| `CODESCENE_PROJECT_ID` | Variable | El número en la URL del proyecto: `codescene.io/projects/<id>/...` |
| `CALIDAD_TAGS_IGNORADOS` | Variable (opcional) | Regex de tags que no se analizan, por ejemplo `^v` |

Si no se define `SONAR_PROJECT_KEY` o `CODESCENE_PROJECT_ID`, esa herramienta se saltea.

Los mismos valores se pueden cargar por terminal:
```bash
R=<usuario-u-org>/<repo>
gh secret set SONAR_TOKEN     -R $R      # pide el valor sin mostrarlo
gh secret set CODESCENE_TOKEN -R $R
gh variable set SONAR_ORG            -R $R -b <org>
gh variable set SONAR_PROJECT_KEY    -R $R -b <project-key>
gh variable set CODESCENE_PROJECT_ID -R $R -b <id>
```

Para consultar las keys y los ids desde la terminal:
```bash
curl -s -H "Authorization: Bearer $SONAR_TOKEN" "https://sonarcloud.io/api/organizations/search?member=true" | jq '.organizations[].key'
curl -s -H "Authorization: Bearer $SONAR_TOKEN" "https://sonarcloud.io/api/projects/search?organization=<org>" | jq '.components[].key'
curl -s -H "Authorization: Bearer $CODESCENE_TOKEN" https://api.codescene.io/v2/projects | jq
```

### 1.5 Configuración obligatoria de las herramientas

**SonarQube Cloud** (dentro del proyecto):
- [ ] **Análisis automático apagado**: *Administration → Analysis Method*. Si queda prendido, el escaneo del pipeline falla.
- [ ] *New Code* en **Previous version**: *Administration → New Code*. Así cada tag se compara contra el anterior.

**CodeScene** (configuración del proyecto):
- [ ] El proyecto apunta a la **rama principal** del repo.
- [ ] **Análisis programado desactivado**, para que solo corra cuando lo lanza el pipeline.

---

## 2. Instalar en el proyecto

### 2.1 Copiar los archivos
```bash
cd <ruta-del-repo>
D=<carpeta-donde-bajaste-los-archivos>
mkdir -p .github/workflows scripts
cp $D/calidad.yml .github/workflows/
cp $D/bajar-analisis.sh $D/calidad-build.sh scripts/
cp $D/sonar-project.properties .
chmod +x scripts/*.sh
git update-index --chmod=+x scripts/*.sh 2>/dev/null || true
```
Antes de commitear, revisar con `git status` que aparezcan los 4 archivos. Si un `cp` falla (por ejemplo, el navegador guardó el archivo con otro nombre, como `calidad (1).yml`), el commit sale incompleto.

### 2.2 Adaptar `scripts/calidad-build.sh`
Poner el lenguaje en la variable `LENGUAJE` y ajustar ese bloque. Hay ejemplos para `python`, `node`, `java-maven`, `go`, `rust`, `cmake` (C/C++) y `contenedor`.

Lo que recibe y hace el hook:
- Recibe `TAG` y `OUT`. Todo lo que deje en `$OUT` se adjunta al Release.
- Tiene que generar el reporte de cobertura **en la misma ruta** que indica `sonar-project.properties`.
- Si termina con error, el pipeline queda en rojo y **Sonar no se corre**.
- El runner (`ubuntu-24.04`) ya trae Python, Node, Java/Maven, Go, Rust, CMake y Docker.

**Si el proyecto ya tiene un CI que compila bien, copiá lo que hace.** Usá las mismas dependencias, los mismos flags y el mismo comando de tests. Si ese CI usa otra imagen (por ejemplo `container: ubuntu:26.04`), usá el bloque `contenedor`, que corre todo dentro de esa imagen con las rutas correctas para Sonar.

### 2.3 Adaptar `sonar-project.properties`
- `sonar.sources` y `sonar.tests`: las carpetas reales del proyecto.
- Descomentar las líneas de cobertura del lenguaje.
- **C/C++**: `sonar.cfamily.compile-commands` es obligatorio. Sin `compile_commands.json`, Sonar no analiza el código.
- No poner `sonar.organization`, `sonar.projectKey` ni `sonar.projectVersion`: los pasa el pipeline.

### 2.4 Commitear
```bash
git add .github scripts sonar-project.properties
git commit -m "Pipeline de calidad (SonarQube Cloud + CodeScene)"
git push origin main
```

---

## 3. Probar con un tag descartable

Antes de medir nada en serio, comprobá que el pipeline funciona de punta a punta.

**Paso 1: subir el tag**
```bash
git tag prueba-1 && git push origin prueba-1
```

**Paso 2: esperar a que termine el pipeline.**
Seguilo en la pestaña *Actions* del repo (workflow **calidad**), o desde la terminal:
```bash
gh run watch
```

**Paso 3: bajar los reportes** (cuando terminó)
```bash
scripts/bajar-analisis.sh prueba-1
```
En el `prueba-1-resumen.txt` tiene que decir `build=success`, `sonar=success` y `codescene=success`, y `prueba-1-sonar-metricas.json` tiene que traer valores.

Si algo falló, ver la sección 7, corregir, commitear y probar con **otro número** (`prueba-2`, `prueba-3`...). No reutilices un tag.

**Limpiar** cuando funcione:
```bash
for t in prueba-1 prueba-2; do gh release delete $t --cleanup-tag --yes 2>/dev/null || git push origin :refs/tags/$t; done
git tag -d prueba-1 prueba-2
```
En SonarQube Cloud, los análisis de prueba quedan en el historial del proyecto. Borralos desde *Activity*, o creá el proyecto de nuevo antes de la corrida base.

---

## 4. Corrida base

Es el flujo principal: medir el proyecto en puntos de control fijos mientras se hacen los cambios.

### 4.1 Puntos de medición y tags

| Punto | Tag | Cuándo |
|---|---|---|
| **M0** | `baseline` | Antes de cualquier cambio: es la línea base |
| **M1** | `<id>-<cambio>` (ej. `R0-login`) | Al terminar cada cambio |
| **M1, reintento** | `<id>-<cambio>-2`, `-3`... | Si el quality gate falló y se corrigió |
| **M2** | `<id>-final` (ej. `R0-final`) | Al terminar la corrida. Se compara contra M0 |

`<id>` identifica la corrida, por ejemplo `R0` para la corrida base.

Reglas de los tags:
- **El tag tiene que ser el último commit de la rama principal.** CodeScene analiza la punta de la rama, no el tag. Si no coinciden, CodeScene no se corre y queda como error.
- Un tag que termina en `-<número>` se toma como reintento del anterior: en Sonar se usa la misma versión, así el "código nuevo" sigue siendo el cambio completo. Por eso **ningún cambio puede terminar en `-<número>`** (por ejemplo, `fix-2`).
- No se reutilizan tags.

### 4.2 M0: línea base
```bash
git tag baseline && git push origin baseline
# esperar a que termine el pipeline (Actions o `gh run watch`)
scripts/bajar-analisis.sh baseline
```
Todo lo que se cambie en el pipeline después de `baseline` no va a estar en los repos de experimento creados a partir de él (sección 8).

### 4.3 Por cada cambio (M1)

**1. Trabajar y commitear normalmente.** Los commits intermedios no disparan análisis.

**2. Cuando el cambio está terminado, subir el tag:**
```bash
git push origin main
git tag R0-login && git push origin R0-login
```

**3. Esperar a que termine el pipeline.** Mientras tanto, **no commitear ni pushear nada a la rama principal**: cambiaría la punta de la rama que analiza CodeScene.

**4. Bajar los reportes:**
```bash
scripts/bajar-analisis.sh R0-login
```

**5. Revisar el quality gate**, en `R0-login-resumen.txt` y `R0-login-sonar-gate.json`:
- Si pasó, seguir con el próximo cambio.
- Si falló, corregir, commitear y taggear el reintento: `R0-login-2`.

**6. Commitear los reportes bajados** (recién ahora):
```bash
git add <carpeta-de-reportes> && git commit -m "Reportes R0-login" && git push origin main
```

### 4.4 M2: cierre
```bash
git tag R0-final && git push origin R0-final
# esperar a que termine el pipeline
scripts/bajar-analisis.sh R0-final
```
Comparar los reportes de `R0-final` contra los de `baseline`.

---

## 5. Reportes

### 5.1 Qué archivos quedan en cada Release

| Archivo | Contenido |
|---|---|
| `<tag>-resumen.txt` | Commit analizado, versión usada en Sonar y estado de cada paso (`build`, `sonar`, `codescene`) |
| `<tag>-build.log` | Salida completa del hook |
| `<tag>-tests.*`, `<tag>-cobertura.txt` | Lo que deje el hook (depende del proyecto) |
| `<tag>-sonar-gate.json` | Si pasó el quality gate y qué condiciones evaluó |
| `<tag>-sonar-metricas.json` | **Todas** las métricas de SonarQube Cloud a nivel proyecto: bugs, vulnerabilidades, code smells, deuda técnica y su ratio, ratings, cobertura (líneas y ramas), duplicación, complejidad, tamaño, y sus versiones de código nuevo (`new_*`, con el valor en `period`) |
| `<tag>-sonar-archivos.json` | Métricas por archivo: líneas, complejidad, complejidad cognitiva, bugs, vulnerabilidades, code smells, deuda, ratings, cobertura y duplicación |
| `<tag>-sonar-issues.json` | Todos los issues abiertos, con regla, severidad, archivo y línea |
| `<tag>-sonar-issues-nuevos.json` | Issues del código nuevo |
| `<tag>-sonar-hotspots.json` | Security hotspots y su estado de revisión |
| `<tag>-codescene.json` | Resumen del proyecto: Code Health promedio (actual, hace un mes, hace un año), Code Health de los hotspots, peor archivo, líneas por lenguaje, commits y autores |
| `<tag>-codescene-files.json` | Por archivo: Code Health, si es hotspot, frecuencia de cambio, code smells (`code_health_rule_violations`), defectos, costo y autores |
| `<tag>-codescene-deuda.json` | Deuda técnica de CodeScene (ranking de friction) |
| `<tag>-codescene-resumen.json` | Calculado desde `codescene-files.json`, solo con las carpetas de `sonar.sources`: Code Health promedio y de hotspots (ponderados por líneas), peor archivo, % de líneas verde/amarillo/rojo, archivos por banda, hotspots, hallazgos y code smells por tipo (con la lista de archivos) |

Si una herramienta no responde, sus archivos **no se crean** y el resumen lo indica. No se estiman valores.

### 5.2 Bajar con el script (recomendado)
```bash
scripts/bajar-analisis.sh <tag>                         # deja todo en reportes-calidad/<tag>/
scripts/bajar-analisis.sh <tag> <carpeta>               # en otra carpeta
CALIDAD_DEST=doc/salidas scripts/bajar-analisis.sh <tag>  # en doc/salidas/<tag>/
```
- Si el pipeline todavía está corriendo, el script lo espera. Si ya terminó, baja directo.
- Si el pipeline terminó con error, igual baja lo que haya y termina con código de error.
- Requiere `gh` autenticado (1.2).

### 5.3 Sin `gh`
- **Desde la web:** *Releases* del repo → el tag → *Assets*.
- **Con `curl`** (solo repos públicos, y una vez que terminó el pipeline):
  ```bash
  TAG=<tag>; R=<usuario-u-org>/<repo>; DEST=reportes-calidad/$TAG; mkdir -p $DEST
  curl -s https://api.github.com/repos/$R/releases/tags/$TAG \
    | jq -r '.assets[].browser_download_url' | xargs -n1 curl -sL --output-dir $DEST -O
  ```

---

## 6. Ver el estado del pipeline
- **Web:** pestaña *Actions* → workflow **calidad** → la corrida del tag. Cada paso muestra su log.
- **Terminal:**
  ```bash
  gh run list --workflow calidad.yml --limit 5
  gh run watch                   # sigue la última corrida en vivo
  gh run view <id> --log-failed  # muestra solo los pasos que fallaron
  ```

El pipeline queda **en rojo** si falló el build, si no pasó el quality gate de Sonar o si CodeScene no terminó. Aun así, siempre publica el Release con lo que haya podido obtener.

---

## 7. Problemas frecuentes

| Síntoma | Causa y solución |
|---|---|
| `Permiso denegado` al correr un script | Falta el permiso de ejecución: `chmod +x scripts/*.sh` y `git update-index --chmod=+x scripts/*.sh`. No usar `sudo` |
| `gh no está autenticado` | `gh auth login` (1.2) |
| `No hay reportes publicados para <tag>` | El pipeline no terminó: esperá y volvé a correr el script |
| `build=failure` | Ver `<tag>-build.log`. Casi siempre falta una librería del sistema o el entorno es distinto al de desarrollo: replicar el CI del proyecto o usar el bloque `contenedor` (2.2) |
| `sonar=failure` y métricas vacías | Ver el paso "SonarQube Cloud" en *Actions*. Causas típicas: análisis automático prendido (1.5), reporte de cobertura inexistente o en otra ruta (2.3), falta `compile_commands.json` en C/C++ |
| `Error during parsing of the generic coverage report` | El build falló o la cobertura no está en la ruta que dice `sonar-project.properties` |
| `codescene=failure`: "El tag no es la punta de main" | Se commiteó algo después del tag. El tag tiene que ser el último commit de la rama principal |
| CodeScene espera 30 minutos y falla | El análisis tarda más, o la API no respondió como se espera. Revisar el proyecto en codescene.io |
| El pipeline corrió con archivos viejos | Un `cp` falló y el commit salió incompleto. Revisar `git show --stat` antes del tag |
| Un tag no disparó nada | El workflow tiene que estar commiteado **en ese commit**, y el tag no tiene que coincidir con `CALIDAD_TAGS_IGNORADOS` |

Limitaciones conocidas:
- Solo funciona en GitHub (GitHub Actions). Para GitLab habría que reescribir el pipeline como `.gitlab-ci.yml`.
- Sonar devuelve como máximo 10.000 issues, hotspots o archivos por consulta. CodeScene trae hasta 1000 archivos.
- Lo que no se baja queda disponible en la web de cada herramienta: change coupling, knowledge distribution / knowledge islands y el detalle de cada hallazgo de CodeScene (función, métrica y líneas: la API solo da tipo de smell y cantidad por archivo), e historial de Sonar.

---

## 8. Crear repositorios para los experimentos

Cada corrida del experimento (R1, R2...) se hace en **su propio repo**, creado a partir del tag `baseline` del repo base, y se trabaja directamente sobre la rama principal. Si dos personas hacen la misma corrida, comparten el repo.

Conviene que todos los repos estén en **una organización de GitHub del equipo**: los secrets se cargan una sola vez a nivel organización, y todos usan la misma organización de SonarQube Cloud con la misma configuración.

Requisito previo: el repo base ya tiene el pipeline probado (sección 3) y el tag `baseline` (4.2).

**El orden importa:** primero el código, después los proyectos de las herramientas y al final el tag `baseline`.

### 8.1 Crear el repo vacío
```bash
gh repo create <org>/<proyecto>-R1 --public
```
Sin README ni `.gitignore`.

### 8.2 Subir el código de `baseline` como rama principal, sin el tag
Desde el repo base:
```bash
git push https://github.com/<org>/<proyecto>-R1.git 'baseline^{commit}:refs/heads/main'
```
Así se copia el historial completo, que CodeScene necesita. No sirve copiar los archivos y hacer un commit nuevo.

### 8.3 Crear los proyectos en las herramientas
- **SonarQube Cloud:** *Analyze new project → Create a project manually*, con key `<org>_<proyecto>-R1`. Apagar el análisis automático y poner *New Code* en **Previous version** (1.5).
- **CodeScene:** un proyecto nuevo apuntando al repo nuevo, rama principal, con el análisis programado desactivado. Anotar el id.

La configuración (reglas, exclusiones, quality gate) tiene que ser **igual en todos los repos**. Si no, los resultados no se pueden comparar.

### 8.4 Cargar secrets y variables
Como en 1.4, con `R=<org>/<proyecto>-R1`. Si los secrets están cargados a nivel organización, solo hacen falta las variables.

### 8.5 M0 del repo de experimento
```bash
git push https://github.com/<org>/<proyecto>-R1.git baseline
# esperar a que termine el pipeline
git clone https://github.com/<org>/<proyecto>-R1.git
cd <proyecto>-R1
scripts/bajar-analisis.sh baseline
```
**Comparar este M0 con el del repo base: tienen que dar igual.** Si difieren, hay una diferencia de configuración que corregir antes de empezar.

### 8.6 Trabajar la corrida
Igual que la sección 4.3 y 4.4, usando el id de la corrida en los tags: `R1-<cambio>`, `R1-<cambio>-2` y `R1-final`.

Al final, juntar los reportes de todas las corridas en el repo base para compararlos.
