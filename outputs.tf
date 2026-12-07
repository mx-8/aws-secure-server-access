# terraform apply
output "server_id" {
  description = "Instance ID, used to connect with Session Manager"
  value       = aws_instance.server.id
}

output "connect_command" {
  description = "copy and paste this to open a shell on the server"
  value       = "aws ssm start-session --target ${aws_instance.server.id} --profile lab"
}
