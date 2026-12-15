# Notificaciones de alarmas de CloudWatch con AWS User Notifications. Desde cero: no hay módulo aprobado.
# Escucha el cambio de estado de las alarmas indicadas (vía EventBridge, sin configurar acciones en la alarma)
# y lo entrega por correo y, opcionalmente, en un canal de Slack y como push en la app móvil de AWS.

# El hub define en qué región guarda User Notifications sus datos. Hay uno por región y cuenta:
# si ya existe (por ejemplo, creado desde la consola), usa create_hub = false.
resource "aws_notifications_notification_hub" "this" {
  count = var.create_hub ? 1 : 0

  notification_hub_region = var.region
}

resource "aws_notifications_notification_configuration" "this" {
  name                 = var.name
  description          = var.description
  aggregation_duration = var.aggregation_duration
  tags                 = var.tags

  depends_on = [aws_notifications_notification_hub.this]
}

resource "aws_notifications_event_rule" "alarms" {
  notification_configuration_arn = aws_notifications_notification_configuration.this.arn
  source                         = "aws.cloudwatch"
  event_type                     = "CloudWatch Alarm State Change"
  regions                        = [var.region]
  event_pattern = jsonencode({
    detail = {
      alarmName = var.alarm_names
      state     = { value = var.states }
    }
  })
}

# Correo: AWS envía un código de activación al crear el contacto; hasta activarlo no llegan avisos.
resource "aws_notificationscontacts_email_contact" "this" {
  count = var.email_address == null ? 0 : 1

  name          = "${var.name}-email"
  email_address = var.email_address
  tags          = var.tags
}

resource "aws_notifications_channel_association" "email" {
  count = var.email_address == null ? 0 : 1

  arn                            = aws_notificationscontacts_email_contact.this[0].arn
  notification_configuration_arn = aws_notifications_notification_configuration.this.arn
}

# App móvil: el dispositivo se registra desde la app (Notifications → Agree → Allow); aquí se asocia su ARN.
resource "aws_notifications_channel_association" "mobile" {
  for_each = toset(var.mobile_device_arns)

  arn                            = each.value
  notification_configuration_arn = aws_notifications_notification_configuration.this.arn
}

# Slack (Amazon Q Developer in chat applications): el aviso llega a un canal del equipo, sin que nadie entre
# a AWS. Requisito manual, una sola vez: autorizar el workspace desde la consola (Amazon Q Developer in chat
# applications → Configure new client → Slack). La API de este servicio no existe en todas las regiones
# (no en us-east-1), por eso el canal se crea en var.chatbot_region; las alarmas pueden estar en otra.
data "aws_iam_policy_document" "chatbot_trust" {
  count = var.slack_channel == null ? 0 : 1

  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["chatbot.amazonaws.com"]
    }
  }
}

# Rol que asume el bot. Solo lectura de CloudWatch: suficiente para mostrar alarmas y gráficos.
resource "aws_iam_role" "chatbot" {
  count = var.slack_channel == null ? 0 : 1

  name               = "${var.name}-chatbot"
  description        = "Amazon Q Developer en Slack: solo lectura de CloudWatch"
  assume_role_policy = data.aws_iam_policy_document.chatbot_trust[0].json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "chatbot" {
  count = var.slack_channel == null ? 0 : 1

  role       = aws_iam_role.chatbot[0].name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"
}

resource "aws_chatbot_slack_channel_configuration" "this" {
  count = var.slack_channel == null ? 0 : 1

  region             = var.chatbot_region
  configuration_name = var.name
  iam_role_arn       = aws_iam_role.chatbot[0].arn
  slack_team_id      = var.slack_channel.team_id
  slack_channel_id   = var.slack_channel.channel_id
  logging_level      = "ERROR"

  # Sin guardrail, AWS aplica AdministratorAccess por defecto a lo que se pida desde el canal.
  guardrail_policy_arns = ["arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"]

  tags = var.tags
}

resource "aws_notifications_channel_association" "slack" {
  count = var.slack_channel == null ? 0 : 1

  arn                            = aws_chatbot_slack_channel_configuration.this[0].chat_configuration_arn
  notification_configuration_arn = aws_notifications_notification_configuration.this.arn
}
