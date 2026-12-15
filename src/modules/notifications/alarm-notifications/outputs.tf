output "configuration_arn" {
  value = aws_notifications_notification_configuration.this.arn
}

output "email_contact_arn" {
  description = "ARN del contacto de correo (para activarlo). Null si no hay correo."
  value       = one(aws_notificationscontacts_email_contact.this[*].arn)
}

output "slack_configuration_arn" {
  description = "ARN del canal de Slack en Amazon Q Developer. Null si no hay Slack."
  value       = one(aws_chatbot_slack_channel_configuration.this[*].chat_configuration_arn)
}
