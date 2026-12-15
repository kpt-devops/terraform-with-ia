# Alertas como código en AWS: CloudWatch + Terraform + IA

Cómo configuré alarmas de CloudWatch como código con Terraform, cómo hice que los avisos lleguen al equipo y cómo me
ayudó la IA a desarrollarlas, revisarlas y validarlas. El caso es una tienda online: un flujo de pedidos con cuatro
formas de fallar, cada una con su alarma.

| Lo que cubre | Sección |
| --- | --- |
| Configurar alarmas y métricas de CloudWatch | [1. Alarmas y métricas](#1-alarmas-y-métricas) |
| Automatizar la infraestructura como código | [2. Infraestructura como código](#2-infraestructura-como-código) |
| Integrar servicios de AWS para avisar al equipo | [3. Notificaciones al equipo](#3-notificaciones-al-equipo) |
| La IA en el desarrollo, la revisión y la validación | [4. Cómo me ayudó la IA](#4-cómo-me-ayudó-la-ia) |
| De la configuración de una alerta a la recepción del aviso | [5. De la alerta al aviso: prueba real](#5-de-la-alerta-al-aviso-prueba-real) |
| Buenas prácticas, aprendizajes y recomendaciones | [6. Lo que aprendí](#6-lo-que-aprendí) |

## La arquitectura

```mermaid
flowchart TB
    subgraph crear["1 · Crear las alarmas: una vez, como código"]
        direction LR
        P["👩‍💻 Persona<br/>pide y revisa"] --> IA["🤖 Agente de IA<br/>propone y revisa"]
        IA --> TF["Terraform<br/>módulo de alarmas<br/>tf-check · plan"]
    end
    subgraph avisar["2 · Avisar: en AWS, cada minuto"]
        direction LR
        T["🛒 Tienda<br/>SQS · Lambda · DLQ"] --> M["Métricas<br/>AWS/Lambda · AWS/SQS"]
        M --> A["⏰ Alarmas<br/>CloudWatch"]
        A --> E["EventBridge<br/>cambio de estado"]
        E --> U["User Notifications"]
        U --> S["💬 Slack del equipo<br/>✉️ correo"]
    end
    TF -- "apply (persona)" --> A
    A -. "consulta de solo lectura<br/>CloudWatch MCP" .-> IA
```

La IA ayuda a crear las alarmas; CloudWatch, EventBridge y User Notifications avisan. Una persona revisa el plan y
aplica: la IA no puede hacerlo.

## El caso: una tienda con cuatro formas de fallar

```mermaid
flowchart LR
    C["🛒 Cliente"] --> Q["Cola SQS<br/>orders-dev"]
    Q --> L["Lambda<br/>orders-dev-consumer"]
    L --> P["💳 Pagos"]
    Q -- "5 intentos fallidos" --> D["DLQ<br/>orders-dev-dlq"]
    I3["3 · Consumidor detenido"] -.-> Q
    I1["1 · Pagos lentos"] -.-> L
    I2["2 · Pagos no responden"] -.-> L
    I4["4 · Datos inválidos"] -.-> D
```

| # | Incidente | Qué ve el cliente | Señal en CloudWatch | Alarma |
| --- | --- | --- | --- | --- |
| 1 | La pasarela de pagos está lenta | El pedido tarda en confirmarse | `Duration` (p90) de la Lambda | `orders-dev-consumer-duration` |
| 2 | La pasarela no responde | El pedido no se confirma | `Errors` (timeouts) | `orders-dev-consumer-errors` |
| 3 | El consumidor se detuvo (trigger desactivado) | Nada: el pedido espera | `ApproximateAgeOfOldestMessage` | `orders-dev-oldest-message-age` |
| 4 | Pedidos con datos inválidos | Su pedido se pierde | Mensajes en la DLQ | `orders-dev-dlq-messages` |

## 1. Alarmas y métricas

**Las métricas ya existen.** Lambda y SQS las publican solas, sin instrumentar nada. Si no hay tráfico no publican un
"0": simplemente falta el dato. Por eso cada alarma define qué hacer sin datos (`treat_missing_data`).

**Una alarma es una regla sobre una métrica.** Cuatro decisiones definen cuándo suena:

| Parámetro | Qué decide | Ejemplo |
| --- | --- | --- |
| `period` | Cada cuánto agrupa los datos | 60 s |
| `evaluation_periods` | Cuántos periodos mira hacia atrás | 5 |
| `datapoints_to_alarm` | Cuántos deben superar el umbral (M de N) | 3 de 5 |
| `treat_missing_data` | Qué hacer sin datos | `notBreaching`: sin datos = OK |

```mermaid
stateDiagram-v2
    [*] --> INSUFFICIENT_DATA: recién creada o en warm-up
    INSUFFICIENT_DATA --> OK: llegan datos dentro del umbral
    OK --> ALARM: M de N periodos fuera del umbral
    ALARM --> OK: la métrica se normaliza
    note right of ALARM: aquí sale el aviso
```

**Partir de lo que recomienda AWS.** En la consola: CloudWatch → Metrics → **Classic metrics** → activar **Alarm
recommendations** → Lambda o SQS. Para la Lambda de la tienda, AWS recomienda 4 alarmas (Duration, Errors, Throttles y
ConcurrentExecutions) y permite descargarlas como Terraform. Usé las que detectan los incidentes de la tienda:

| Alarma | Estadística | Umbral | Recomendación de AWS | En dev |
| --- | --- | --- | --- | --- |
| Duration | `p90` | > 7000 ms | p90, umbral menor al timeout, 15 de 15 | 3 de 3 |
| Errors | `Sum` | > 0 | Sum, umbral > 0, 3 de 3 | 3 de 5 |
| Edad del mensaje | `Maximum` | ≥ 60 s | Maximum, 50 % sobre el procesamiento máximo, 15 de 15 | 3 de 3 |
| DLQ | `Maximum` | > 0 | — | 1 de 1 |

**Warm-up (novedad de CloudWatch, agosto 2026).** Al crear una alarma, puede esperar en `INSUFFICIENT_DATA` hasta
tener datos, o hasta N minutos, sin avisar. Así un recurso recién desplegado no genera avisos falsos.

## 2. Infraestructura como código

Cada alarma es un bloque de Terraform que usa el mismo módulo:

```hcl
module "queue_age" {
  source = "../../modules/cloudwatch/metric-alarm"

  name        = "orders-dev-oldest-message-age"
  namespace   = "AWS/SQS"
  metric_name = "ApproximateAgeOfOldestMessage"
  dimensions  = { QueueName = "orders-dev" }
  statistic   = "Maximum"

  threshold           = try(local.cfg.age_threshold_seconds, 300)
  evaluation_periods  = try(local.cfg.age_evaluation_periods, 15)
  datapoints_to_alarm = try(local.cfg.age_datapoints_to_alarm, 15)
  treat_missing_data  = "notBreaching"
  warm_up             = local.warm_up

  description = "Qué significa… Impacto… Qué revisar primero…"
}
```

| Idea | Cómo se aplica |
| --- | --- |
| Se revisa como cualquier código | Pull request, `plan` y validaciones antes de llegar a AWS |
| Mismo código, cualquier entorno | Los umbrales viven en la config de cada entorno (SSM). Los defaults siguen la recomendación de AWS; dev los acorta para probar en minutos |
| Un módulo, una convención | Nombre, M de N, percentiles y warm-up se deciden una vez en `cloudwatch/metric-alarm` |
| El runbook viaja con la alarma | La `description` dice qué significa, el impacto y qué revisar primero |
| Validación automática | `scripts/tf-check.sh`: fmt, validate, tflint, tests y checkov |

## 3. Notificaciones al equipo

Las alarmas **no tienen acciones ni SNS**. Cada cambio de estado genera un evento en EventBridge sin configurar nada, y
**AWS User Notifications** lo filtra y lo entrega:

| Canal | Quién lo ve | ¿Hay que entrar a AWS? |
| --- | --- | --- |
| **Slack** (vía Amazon Q Developer in chat applications) | Todo el equipo del canal | No |
| Correo (puede ser una lista) | Quien esté en la dirección | No |

Desde el canal de Slack, el equipo consulta el estado y el runbook sin abrir la consola:

| Acción en Slack | Resultado |
| --- | --- |
| Aviso de ALARM y de OK, con su gráfico | ✅ |
| `@Amazon Q cloudwatch describe-alarms --alarm-name-prefix orders-dev- --region us-east-1` | ✅ Las alarmas con su runbook |
| `@Amazon Q cloudwatch set-alarm-state …` (intento de escritura) | ✅ Rechazado: `403 AccessDenied` |

Dos cosas que aprendí configurándolo:

- **Sin guardrail, AWS aplica `AdministratorAccess` por defecto** a lo que se pida desde el canal. Aquí el rol y el
  guardrail son de solo lectura (`CloudWatchReadOnlyAccess`): el bot puede mirar, no tocar.
- **La API de Amazon Q Developer in chat applications no existe en `us-east-1`.** El canal se crea en `us-east-2`; las
  alarmas siguen en `us-east-1`.

El aviso de AWS lo entiende el equipo técnico. Para negocio, el mismo evento puede ir a una Lambda que escriba un
mensaje en lenguaje simple en otro canal (no implementado aquí).

## 4. Cómo me ayudó la IA

| Etapa | Qué hizo la IA | Qué hice yo |
| --- | --- | --- |
| **Desarrollo** | Escribió el Terraform de las alarmas y de las notificaciones con los módulos del repo | Revisé cada `plan` y apliqué |
| **Revisión** | Un agente comparó las alarmas con lo que recomienda AWS y con el patrón real de las métricas | Revisé su análisis y aprobé qué crear |
| **Validación** | Cada cambio pasó por `tf-check` automáticamente | Revisé que el agente no se saltara reglas |

El agente trabaja en fases y se detiene antes de crear nada:

```mermaid
flowchart LR
    R["Recomendaciones<br/>de AWS"] --> P["Patrones de<br/>las métricas"]
    P --> V["Validación<br/>contra datos reales"]
    V --> H{"Aprobación<br/>humana"}
    H -- "sí" --> C["Crea el Terraform<br/>tf-check"]
    H -- "no" --> F["Fin"]
```

Sus límites no están en el prompt:

| Límite | Dónde |
| --- | --- |
| Rol de AWS de solo lectura para consultar CloudWatch | Perfil `terraform-with-ia-agent` en `.mcp.json` |
| `terraform apply`, `destroy`, `state` e `import` bloqueados | `.claude/settings.json` |
| Validación en cada edición | Hook con `scripts/tf-check.sh` |
| Argumentos y versiones verificados contra el registry | Terraform MCP |

**Lo que pasó en la revisión (13 de diciembre):**

| | Resultado |
| --- | --- |
| ✅ Encontró un hueco real | La alarma de la DLQ no existía en la cuenta. Era la única que detecta los pedidos rechazados uno a uno |
| ✅ Descartó con razones | Throttles y ConcurrentExecutions: ya los cubren otras alarmas |
| ✅ No inventó | Con poco tráfico no ajustó umbrales con estadística; se quedó con la recomendación de AWS |
| ❌ Se equivocó en un dato | No vio la prueba de esa misma noche: su ventana de tiempo no la incluía, por la diferencia con UTC |
| ❌ Una propuesta incompleta | Subir un umbral sin considerar el M de N |

Detecté los errores al revisar y corregí sus instrucciones. La IA me ahorró trabajo y encontró algo que yo no había
visto, pero sus conclusiones necesitan revisión humana.

## 5. De la alerta al aviso: prueba real

Incidente 3, el 13 de diciembre: desactivé el trigger de la cola y envié 5 pedidos.

```mermaid
xychart-beta
    title "Edad del pedido más antiguo (s) · umbral 60 s"
    x-axis ["22:39", "22:40", "22:41", "22:42", "22:43"]
    y-axis "segundos" 0 --> 200
    line [0, 58, 120, 178, 178]
```

| Hora (UTC-5) | Qué pasó |
| --- | --- |
| 22:39 | Trigger desactivado, 5 pedidos en la cola |
| 22:40 | 58 s: a 2 segundos del umbral, no cuenta |
| 22:41 – 22:43 | 120, 178 y 178 s: 3 de 3 sobre el umbral |
| 22:45 | **Aviso de ALARM en Slack**, con el gráfico |
| 22:51 | Trigger reactivado, edad en 0: **aviso de OK** |

Unos 6 minutos del incidente al aviso con la config de dev; el mensaje llegó a Slack el mismo minuto del cambio de
estado. Con los valores de producción (300 s, 15 de 15) serían unos 20 minutos.

Para repetirla:

```bash
UUID=$(aws lambda list-event-source-mappings --function-name orders-dev-consumer \
  --query 'EventSourceMappings[0].UUID' --output text)
aws lambda update-event-source-mapping --uuid "$UUID" --no-enabled
demos/dlq-approval/scripts/send-orders.sh dev 5
# ~6 min: aviso de ALARM en Slack
aws lambda update-event-source-mapping --uuid "$UUID" --enabled
# ~2 min: aviso de OK
```

Para probar solo el aviso, sin provocar un incidente:

```bash
aws cloudwatch set-alarm-state --alarm-name orders-dev-consumer-errors \
  --state-value ALARM --state-reason "Prueba de notificación"
```

## 6. Lo que aprendí

**Buenas prácticas**

| Práctica | Por qué |
| --- | --- |
| Revisión humana siempre | La IA propone; el `plan` se revisa y el `apply` lo hace una persona |
| Mínimo privilegio, también para los bots | El agente y el bot de Slack son de solo lectura |
| Nada sensible en prompts | Ni credenciales, ni datos de clientes, ni identificadores de cuentas |
| Menos alarmas, mejores | Cada alarma con un incidente claro, un responsable y un runbook |

**Aprendizajes**

| Aprendizaje | Por qué |
| --- | --- |
| Una alarma por punto del flujo, no solo `Errors` | Con `ReportBatchItemFailures`, los pedidos rechazados uno a uno no suben `Errors`; se pierden con la alarma en verde |
| Partir de la recomendación de AWS | Sin datos suficientes, es mejor punto de partida que adivinar |
| Separar valores de prueba y de producción | 3 minutos sirven para probar; 15 de 15 evita ruido real |
| `treat_missing_data` depende del caso | Sin invocaciones es normal (`notBreaching`); sin ventas sería un problema (`breaching`) |
| Slack para el equipo | El push al celular exige que cada persona tenga usuario de AWS |

**Recomendaciones para tu entorno**

| Recomendación | Cómo |
| --- | --- |
| Empieza por lo que hoy resuelves a mano | DLQ con mensajes, colas detenidas, timeouts |
| Avisa al canal del equipo | Slack, Teams o una lista de correo, no a una sola persona |
| Escala sin copiar alarmas | `for_each` por recurso, o una alarma de Metrics Insights que vigile cada cola por separado |
| Convive con lo que ya tienes | Dashboards donde ya los miras; alarmas nativas para reaccionar en minutos |

## Puesta en marcha

```bash
cp src/deployments/orders-alarms/config.example.json src/deployments/orders-alarms/config.dev.json
# notify_email, slack_channel y, si ya existe un hub de User Notifications, "create_notification_hub": false
./scripts/config-push.sh dev orders-alarms     # config.dev.json no se versiona: se sube a SSM
./scripts/tf-check.sh < /dev/null
./scripts/tf.sh dev orders-alarms plan
./scripts/tf.sh dev orders-alarms apply        # lo ejecuta una persona
```

| Paso extra | Cómo |
| --- | --- |
| Activar el correo | Clic en el correo de verificación que envía AWS |
| Conectar Slack (una vez) | Consola → **Amazon Q Developer in chat applications** → Configure new client → Slack. Copiar el Workspace ID (`T…`) y el Channel ID (`C…`) a `slack_channel` |
| Invitar al bot | En el canal: `/invite @Amazon Q` |

| Requisito | Notas |
| --- | --- |
| Deployment `sqs-orders` aplicado | La tienda: cola, DLQ y consumidor |
| AWS provider ≥ 6.64 | `warm_up_configuration` y recursos `aws_notifications_*` |
| `uv` y Docker | Para el CloudWatch MCP y el Terraform MCP |

## Archivos

| Ruta | Para qué |
| --- | --- |
| `src/deployments/orders-alarms/` | Las alarmas y su notificación |
| `src/modules/cloudwatch/metric-alarm/` | Módulo de alarmas: M de N, percentiles y warm-up |
| `src/modules/notifications/alarm-notifications/` | User Notifications: correo y Slack |
| `src/apps/orders-consumer/handler.py` | `SIMULATE_DELAY_SECONDS` para simular pagos lentos o caídos |
| `.mcp.json`, `.claude/settings.json` | Las fuentes y los límites del agente de IA |

## Pendientes

| Pendiente | Estado |
| --- | --- |
| Alarma de la DLQ (incidente 4) | La encontró la revisión con IA; se crea en `orders-alarms` |
| Evals del agente | Por escribir, a partir de los casos de la revisión |
| Mensaje en lenguaje simple para negocio | Idea, no implementada |
