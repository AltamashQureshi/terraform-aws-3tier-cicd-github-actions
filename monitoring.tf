resource "aws_sns_topic" "alerts" { name = "${local.name}-alerts" }

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

locals {
  alarms = {
    web-cpu = { ns = "AWS/EC2", metric = "CPUUtilization", dim = "InstanceId", id = aws_instance.web.id, threshold = 80, op = "GreaterThanThreshold" }
    app-cpu = { ns = "AWS/EC2", metric = "CPUUtilization", dim = "InstanceId", id = aws_instance.app.id, threshold = 80, op = "GreaterThanThreshold" }
    db-cpu  = { ns = "AWS/RDS", metric = "CPUUtilization", dim = "DBInstanceIdentifier", id = aws_db_instance.db.identifier, threshold = 80, op = "GreaterThanThreshold" }
    db-disk = { ns = "AWS/RDS", metric = "FreeStorageSpace", dim = "DBInstanceIdentifier", id = aws_db_instance.db.identifier, threshold = 2000000000, op = "LessThanThreshold" }
  }
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each            = local.alarms
  alarm_name          = "${local.name}-${each.key}"
  namespace           = each.value.ns
  metric_name         = each.value.metric
  dimensions          = { (each.value.dim) = each.value.id }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = each.value.threshold
  comparison_operator = each.value.op
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_budgets_budget" "monthly" {
  name         = "${local.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }
}
