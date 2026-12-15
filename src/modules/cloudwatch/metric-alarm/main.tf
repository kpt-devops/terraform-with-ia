# Alarma de CloudWatch sobre una métrica. Recurso nativo (antes: terraform-aws-modules/cloudwatch//modules/metric-alarm)
# porque el módulo del registry aún no expone warm_up_configuration. Sin acciones obligatorias: el cambio de estado
# también llega a EventBridge.
resource "aws_cloudwatch_metric_alarm" "this" {
  alarm_name        = var.name
  alarm_description = var.description

  namespace          = var.namespace
  metric_name        = var.metric_name
  dimensions         = var.dimensions
  statistic          = var.extended_statistic == null ? var.statistic : null
  extended_statistic = var.extended_statistic
  period             = var.period

  evaluation_periods  = var.evaluation_periods
  datapoints_to_alarm = var.datapoints_to_alarm
  comparison_operator = var.comparison_operator
  threshold           = var.threshold
  treat_missing_data  = var.treat_missing_data

  # Warm-up (CloudWatch, agosto 2026): tras crear la alarma, espera en INSUFFICIENT_DATA sin ejecutar acciones.
  # Solo aplica una vez, al crearla.
  dynamic "warm_up_configuration" {
    for_each = var.warm_up == null ? [] : [var.warm_up]
    content {
      warm_up_period_duration_in_minutes              = warm_up_configuration.value.minutes
      only_start_evaluating_after_warm_up_period_ends = warm_up_configuration.value.wait_full_period ? true : null
    }
  }

  alarm_actions = var.alarm_actions
  ok_actions    = var.ok_actions

  tags = var.tags
}

# Las alarmas creadas con la versión anterior (módulo del registry) se mueven sin recrearse.
moved {
  from = module.alarm.aws_cloudwatch_metric_alarm.this[0]
  to   = aws_cloudwatch_metric_alarm.this
}
