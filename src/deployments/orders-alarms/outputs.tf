output "alarm_names" {
  value = {
    duration = module.consumer_duration.name
    errors   = module.consumer_errors.name
    age      = module.queue_age.name
    dlq      = module.dlq_messages.name
  }
}

output "notification_configuration_arn" {
  value = module.notifications.configuration_arn
}

output "email_contact_arn" {
  description = "Para activar el correo: aws notificationscontacts send-activation-code --arn <este valor>"
  value       = module.notifications.email_contact_arn
}
