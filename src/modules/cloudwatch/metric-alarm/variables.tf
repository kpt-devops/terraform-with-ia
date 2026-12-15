variable "name" {
  description = "Nombre de la alarma."
  type        = string
}

variable "description" {
  description = "Qué significa que la alarma esté en ALARM."
  type        = string
}

variable "namespace" {
  description = "Namespace de la métrica (por ejemplo, AWS/SQS)."
  type        = string
}

variable "metric_name" {
  description = "Nombre de la métrica."
  type        = string
}

variable "dimensions" {
  description = "Dimensiones de la métrica."
  type        = map(string)
}

variable "statistic" {
  description = "Estadística: Average, Sum, Minimum, Maximum o SampleCount."
  type        = string
  default     = "Maximum"
}

variable "extended_statistic" {
  description = "Percentil (por ejemplo, p90). Si se define, reemplaza a statistic."
  type        = string
  default     = null
}

variable "period" {
  description = "Periodo de evaluación en segundos."
  type        = number
  default     = 60
}

variable "evaluation_periods" {
  description = "Periodos consecutivos que deben cumplir la condición."
  type        = number
  default     = 1
}

variable "datapoints_to_alarm" {
  description = "Cuántos de los evaluation_periods deben superar el umbral (M de N). Null = todos."
  type        = number
  default     = null
}

variable "comparison_operator" {
  description = "Operador: GreaterThanThreshold, LessThanThreshold, etc."
  type        = string
  default     = "GreaterThanThreshold"
}

variable "threshold" {
  description = "Umbral."
  type        = number
}

variable "treat_missing_data" {
  description = "Cómo tratar los datos faltantes: notBreaching, breaching, ignore o missing."
  type        = string
  default     = "notBreaching"
}

variable "warm_up" {
  description = <<-EOT
    Warm-up tras crear la alarma (null = sin warm-up). minutes: 1 a 2880.
    wait_full_period = false: termina antes, en cuanto la ventana de evaluación tiene datos.
    wait_full_period = true: espera siempre los minutos completos (útil si el arranque genera picos).
  EOT
  type = object({
    minutes          = number
    wait_full_period = optional(bool, false)
  })
  default = null

  validation {
    condition     = var.warm_up == null || (try(var.warm_up.minutes, 0) >= 1 && try(var.warm_up.minutes, 0) <= 2880)
    error_message = "warm_up.minutes debe estar entre 1 y 2880."
  }
}

variable "alarm_actions" {
  description = "ARNs a notificar al pasar a ALARM (opcional)."
  type        = list(string)
  default     = []
}

variable "ok_actions" {
  description = "ARNs a notificar al volver a OK (opcional)."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags obligatorios: Project, Environment, Owner, CostCenter."
  type        = map(string)
}
