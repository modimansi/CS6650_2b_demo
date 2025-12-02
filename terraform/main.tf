# Wire together four focused modules: network, ecr, logging, ecs.

module "network" {
  source         = "./modules/network"
  service_name   = var.service_name
  container_port = var.container_port
}

module "ecr" {
  source          = "./modules/ecr"
  repository_name = var.ecr_repository_name
}

module "logging" {
  source            = "./modules/logging"
  service_name      = var.service_name
  retention_in_days = var.log_retention_days
}

# Messaging infrastructure (SNS + SQS)
module "messaging" {
  source       = "./modules/messaging"
  service_name = var.service_name
}

# Lambda function for serverless order processing (Phase 6)
module "lambda" {
  source = "./modules/lambda"

  service_name       = var.service_name
  lambda_zip_path    = "../lambda/payments_processor/function.zip"
  sns_topic_arn      = module.messaging.sns_topic_arn
  memory_size        = 512
  timeout            = 10
  region             = var.aws_region
  log_retention_days = var.log_retention_days
}

# IAM role for ECS tasks (LocalStack)
resource "aws_iam_role" "ecs_task_role" {
  name = "${var.service_name}-ecs-task-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

# Simple ECS deployment (no ALB, no auto-scaling)
module "ecs" {
  source             = "./modules/ecs"
  service_name       = var.service_name
  image              = "${module.ecr.repository_url}:latest"
  container_port     = var.container_port
  subnet_ids         = module.network.public_subnet_ids  # Use public subnets for direct access
  security_group_ids = [module.network.ecs_security_group_id]
  execution_role_arn = aws_iam_role.ecs_task_role.arn
  task_role_arn      = aws_iam_role.ecs_task_role.arn
  log_group_name     = module.logging.log_group_name
  ecs_count          = 1  # Single task
  region             = var.aws_region
  # Explicitly set Fargate task size
  cpu                = "256"
  memory             = "512"
  # Pass SNS/SQS configuration as environment variables
  sns_topic_arn      = module.messaging.sns_topic_arn
  sqs_queue_url      = module.messaging.sqs_queue_url
  # Pass worker count for scaling payment processors
  worker_count       = var.worker_count
}


// (LocalStack) Build image locally only – no push to real ECR here.
// If you don't need images for LocalStack tests, you can comment this out.
resource "docker_image" "app" {
  # Use the URL from the ecr module, and tag it "latest"
  name = "${module.ecr.repository_url}:latest"

  build {
    # relative path from terraform/ → src/
    context = "../src"
    # Dockerfile defaults to "Dockerfile" in that context
  }
}
