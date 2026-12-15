variable "name" {
  description = "Nombre de la configuración de notificaciones (letras, números, _ y -)."
  type        = string
}

variable "description" {
  description = "Qué avisa esta configuración."
  type        = string
}

variable "region" {
  description = "Región de las alarmas y del hub de User Notifications."
  type        = string
}

variable "alarm_names" {
  description = "Alarmas de CloudWatch que disparan la notificación."
  type        = list(string)
}

variable "states" {
  description = "Estados que notifican: ALARM y, para avisar la recuperación, OK."
  type        = list(string)
  default     = ["ALARM", "OK"]
}

variable "aggregation_duration" {
  description = "Agrupar avisos: NONE (inmediato), SHORT (5 min) o LONG (12 h)."
  type        = string
  default     = "NONE"
}

variable "create_hub" {
  description = "Crea el hub de User Notifications en la región. false si ya existe uno."
  type        = bool
  default     = true
}

variable "email_address" {
  description = "Correo que recibe los avisos (requiere activación). Null = sin correo."
  type        = string
  default     = null
}

variable "mobile_device_arns" {
  description = "ARNs de dispositivos registrados en la app móvil de AWS (arn:aws:consoleapp:...)."
  type        = list(string)
  default     = []
}

variable "slack_channel" {
  description = "Canal de Slack que recibe los avisos: team_id (T...) y channel_id (C...). Null = sin Slack."
  type = object({
    team_id    = string
    channel_id = string
  })
  default = null

  validation {
    condition     = var.slack_channel == null || (can(regex("^T[A-Z0-9]+$", try(var.slack_channel.team_id, ""))) && can(regex("^C[A-Z0-9]+$", try(var.slack_channel.channel_id, ""))))
    error_message = "slack_channel.team_id empieza con T y channel_id con C (ver README)."
  }
}

variable "chatbot_region" {
  description = "Región de la API de Amazon Q Developer in chat applications (us-east-2, us-west-2, eu-west-1 o ap-southeast-1)."
  type        = string
  default     = "us-east-2"
}

variable "tags" {
  description = "Tags obligatorios: Project, Environment, Owner, CostCenter."
  type        = map(string)
}
