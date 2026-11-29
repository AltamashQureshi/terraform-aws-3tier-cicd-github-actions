output "web_url" { value = "http://${aws_instance.web.public_ip}" }
output "app_private_ip" { value = aws_instance.app.private_ip }
output "db_endpoint" { value = aws_db_instance.db.endpoint }
output "release_bucket" { value = aws_s3_bucket.releases.id }
output "web_ssm_session" { value = "aws ssm start-session --target ${aws_instance.web.id}" }
