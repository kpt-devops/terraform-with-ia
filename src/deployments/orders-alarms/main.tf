# Demo 3: alarmas como código para la tienda online. Cuatro incidentes del procesamiento de pedidos
# (deployment sqs-orders), cada uno con su alarma, y una sola notificación con AWS User Notifications
# (correo y app móvil de AWS). Guía: demos/cloudwatch-alarms.
#
# | Incidente                          | Alarma                          | Métrica                              |
# | ---------------------------------- | ------------------------------- | ------------------------------------ |
# | 1. La pasarela de pagos está lenta | <consumidor>-duration           | AWS/Lambda Duration p90              |
# | 2. La pasarela no responde         | <consumidor>-errors             | AWS/Lambda Errors (timeouts)         |
# | 3. El consumidor se detuvo         | orders-<env>-oldest-message-age | AWS/SQS ApproximateAgeOfOldestMessage|
# | 4. Pedidos con datos inválidos     | orders-<env>-dlq-messages       | AWS/SQS en la DLQ                    |

locals {
  env           = module.env.environment
  cfg           = module.env.config
  queue_name    = "orders-${local.env}"
  consumer_name = "${local.queue_name}-consumer"

  # Warm-up (CloudWatch, agosto 2026) para las alarmas nuevas: no evalúan hasta tener la ventana completa
  # de datos, como máximo warm_up_minutes. Así un despliegue nuevo no manda avisos falsos.
  warm_up = try(local.cfg.warm_up_minutes, 30) == null ? null : {
    minutes          = try(local.cfg.warm_up_minutes, 30)
    wait_full_period = try(local.cfg.warm_up_wait_full_period, false)
  }
}

module "env" {
  source  = "../../utils/environment"
  project = "orders-alarms"
}

module "tagger" {
  source      = "../../utils/tagger"
  project     = "orders-alarms"
  cost_center = "demos"
}

# Incidente 1. Recomendación de AWS: p90, periodo 60 s, 15 de 15, umbral menor al timeout de la función (10 s).
module "consumer_duration" {
  source = "../../modules/cloudwatch/metric-alarm"

  name               = "${local.consumer_name}-duration"
  namespace          = "AWS/Lambda"
  metric_name        = "Duration"
  dimensions         = { FunctionName = local.consumer_name }
  extended_statistic = "p90"
  period             = 60
  threshold          = try(local.cfg.duration_threshold_ms, 7000)

  evaluation_periods  = try(local.cfg.duration_evaluation_periods, 15)
  datapoints_to_alarm = try(local.cfg.duration_datapoints_to_alarm, 15)
  treat_missing_data  = "notBreaching"
  warm_up             = local.warm_up

  description = join(" ", [
    "Qué significa: el 90 % de las invocaciones del consumidor de pedidos tarda más de lo esperado.",
    "Impacto: los pedidos se confirman tarde y, si llega al timeout (10 s), empiezan los errores.",
    "Qué revisar: 1) Latencia del proveedor de pagos.",
    "2) Logs Insights en /aws/lambda/${local.consumer_name}: stats max(@duration) by bin(1m).",
    "3) CloudTrail: despliegues o cambios de configuración recientes.",
  ])

  tags = module.tagger.tags
}

# Incidente 2. Recomendación de AWS: Sum, periodo 60 s, umbral > 0, 3 de 3. Aquí 3 de 5 para detectar
# también fallos intermitentes. Ojo: los pedidos rechazados uno a uno (ReportBatchItemFailures) no
# cuentan como Errors; los timeouts y las excepciones no capturadas, sí.
module "consumer_errors" {
  source = "../../modules/cloudwatch/metric-alarm"

  name        = "${local.consumer_name}-errors"
  namespace   = "AWS/Lambda"
  metric_name = "Errors"
  dimensions  = { FunctionName = local.consumer_name }
  statistic   = "Sum"
  period      = 60
  threshold   = try(local.cfg.errors_threshold, 0)

  evaluation_periods  = try(local.cfg.errors_evaluation_periods, 5)
  datapoints_to_alarm = try(local.cfg.errors_datapoints_to_alarm, 3)
  treat_missing_data  = "notBreaching" # sin invocaciones, Lambda no publica Errors
  warm_up             = local.warm_up

  description = join(" ", [
    "Qué significa: las invocaciones del consumidor de pedidos terminan con error (excepción o timeout).",
    "Impacto: el lote completo se reintenta y, tras 5 intentos, los pedidos pasan a la DLQ.",
    "Qué revisar: 1) Logs Insights en /aws/lambda/${local.consumer_name}: filter @message like /Task timed out/.",
    "2) CloudTrail: UpdateFunctionConfiguration reciente sobre la función.",
    "3) Corregida la causa, reprocesar la DLQ con el flujo dlq-approval.",
  ])

  tags = module.tagger.tags
}

# Incidente 3. Recomendación de AWS: Maximum, periodo 60 s, >= umbral, 15 de 15; umbral 50 % sobre el
# tiempo máximo de procesamiento esperado.
module "queue_age" {
  source = "../../modules/cloudwatch/metric-alarm"

  name                = "${local.queue_name}-oldest-message-age"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateAgeOfOldestMessage"
  dimensions          = { QueueName = local.queue_name }
  statistic           = "Maximum"
  period              = 60
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = try(local.cfg.age_threshold_seconds, 300)

  evaluation_periods  = try(local.cfg.age_evaluation_periods, 15)
  datapoints_to_alarm = try(local.cfg.age_datapoints_to_alarm, 15)
  treat_missing_data  = "notBreaching"
  warm_up             = local.warm_up

  description = join(" ", [
    "Qué significa: hay pedidos esperando en la cola ${local.queue_name} más de lo normal; nadie los consume.",
    "Impacto: los clientes no reciben la confirmación de su pedido.",
    "Qué revisar: 1) El trigger SQS de ${local.consumer_name}: ¿está desactivado? (aws lambda list-event-source-mappings).",
    "2) Throttles y concurrencia de la función.",
    "3) CloudTrail: UpdateEventSourceMapping reciente.",
  ])

  tags = module.tagger.tags
}

# Incidente 4. Pedidos rechazados uno a uno: con ReportBatchItemFailures la invocación termina bien y Errors
# se queda en 0; tras max_receive_count intentos el pedido llega a la DLQ. En una DLQ cualquier mensaje es un
# incidente: Maximum > 0, 1 de 1 (AWS recomienda Average 15 de 15 para colas activas, demasiado lento aquí).
# notBreaching: vacía e inactiva, SQS deja de publicar la métrica de la DLQ; sin datos es lo normal.
module "dlq_messages" {
  source = "../../modules/cloudwatch/metric-alarm"

  name        = "${local.queue_name}-dlq-messages"
  namespace   = "AWS/SQS"
  metric_name = "ApproximateNumberOfMessagesVisible"
  dimensions  = { QueueName = "${local.queue_name}-dlq" }
  statistic   = "Maximum"
  period      = 60
  threshold   = try(local.cfg.dlq_threshold, 0)

  evaluation_periods  = try(local.cfg.dlq_evaluation_periods, 1)
  datapoints_to_alarm = try(local.cfg.dlq_datapoints_to_alarm, 1)
  treat_missing_data  = "notBreaching"
  warm_up             = local.warm_up

  description = join(" ", [
    "Qué significa: hay pedidos en la DLQ ${local.queue_name}-dlq; el consumidor los rechazó max_receive_count veces (config de sqs-orders).",
    "Con ReportBatchItemFailures estos rechazos NO suben Errors: esta alarma es la única que los ve.",
    "Impacto: esos pedidos no se cobran ni se confirman hasta reprocesarlos.",
    "Qué revisar: 1) Logs Insights en /aws/lambda/${local.consumer_name}:",
    "filter @message like /Fallo al procesar el mensaje/ | stats count(*) by errorType, errorMessage.",
    "2) Cruzar el messageId de los mensajes de la DLQ con ese log (SQS conserva el id).",
    "3) CloudTrail: despliegues o UpdateFunctionConfiguration recientes sobre ${local.consumer_name}.",
    "4) Corregida la causa, reprocesar la DLQ (redrive a ${local.queue_name}).",
  ])

  tags = module.tagger.tags
}

module "notifications" {
  source = "../../modules/notifications/alarm-notifications"

  name        = "${local.queue_name}-alarms"
  description = "Alarmas del procesamiento de pedidos de la tienda (${local.env})"
  region      = var.region
  alarm_names = distinct(concat(
    [module.consumer_duration.name, module.consumer_errors.name, module.queue_age.name, module.dlq_messages.name],
    try(local.cfg.extra_alarm_names, []),
  ))

  create_hub         = try(local.cfg.create_notification_hub, true)
  email_address      = try(local.cfg.notify_email, null)
  mobile_device_arns = try(local.cfg.mobile_device_arns, [])
  slack_channel      = try(local.cfg.slack_channel, null) # { team_id = "T...", channel_id = "C..." }

  tags = module.tagger.tags
}
