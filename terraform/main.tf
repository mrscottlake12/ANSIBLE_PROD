terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region = "us-east-2"
}

# 1. Custom VPC Networking (Public + Private Subnets)
resource "aws_vpc" "lab_vpc" {
  cidr_block           = "10.50.0.0/16"
  enable_dns_hostnames = true
  tags                 = { Name = "awx-custom-vpc" }
}

resource "aws_internet_gateway" "lab_igw" {
  vpc_id = aws_vpc.lab_vpc.id
  tags   = { Name = "awx-lab-igw" }
}

resource "aws_subnet" "public_sub" {
  vpc_id                  = aws_vpc.lab_vpc.id
  cidr_block              = "10.50.1.0/24"
  availability_zone       = "us-east-2a"
  map_public_ip_on_launch = true
  tags                    = { Name = "awx-public-subnet" }
}

resource "aws_subnet" "private_sub" {
  vpc_id            = aws_vpc.lab_vpc.id
  cidr_block        = "10.50.2.0/24"
  availability_zone = "us-east-2b"
  tags              = { Name = "awx-private-subnet" }
}

resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.lab_vpc.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.lab_igw.id
  }
  tags = { Name = "awx-public-rt" }
}

resource "aws_route_table_association" "public_assoc" {
  subnet_id      = aws_subnet.public_sub.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_security_group" "web_sg" {
  name        = "awx-terraform-web-sg"
  description = "Allow SSH and HTTP"
  vpc_id      = aws_vpc.lab_vpc.id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# 2. Private S3 Bucket for Automated Log Backups
resource "random_id" "bucket_suffix" {
  byte_length = 4
}

resource "aws_s3_bucket" "log_bucket" {
  bucket        = "awx-lab-backups-${random_id.bucket_suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "block_public" {
  bucket                  = aws_s3_bucket.log_bucket.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# 3. Keyless IAM Role & Instance Profile for EC2 -> S3 & CloudWatch
resource "aws_iam_role" "ec2_role" {
  name = "awx-ec2-s3-cw-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.${"amazonaws.com"}" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "s3_attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonS3FullAccess"
}

resource "aws_iam_role_policy_attachment" "cw_attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "awx-ec2-instance-profile"
  role = aws_iam_role.ec2_role.name
}

# 4. Ubuntu 24.04 AMI Lookup & 2 EC2 Nodes Tagged for AWX Dynamic Inventory
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_instance" "awx_nodes" {
  count                  = 2
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  key_name               = "awx-lab-key"
  subnet_id              = aws_subnet.public_sub.id
  vpc_security_group_ids = [aws_security_group.web_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2_profile.name

  tags = {
    Name = "awx-tf-node-${count.index + 1}"
    Env  = "aws-lab"
  }
}

# 5. CloudWatch CPU Alarm
resource "aws_cloudwatch_metric_alarm" "high_cpu" {
  count               = 2
  alarm_name          = "awx-node-${count.index + 1}-high-cpu"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 300
  statistic           = "Average"
  threshold           = 75
  alarm_description   = "Alert when EC2 CPU exceeds 75%"
  dimensions = {
    InstanceId = aws_instance.awx_nodes[count.index].id
  }
}

output "instance_public_ips" {
  value = aws_instance.awx_nodes[*].public_ip
}

output "s3_backup_bucket" {
  value = aws_s3_bucket.log_bucket.bucket
}

# 6. Official Rocky Linux 9 AMI Lookup & 3 Additional EC2 Nodes
data "aws_ami" "rocky9" {
  most_recent = true
  owners      = ["792107900819"]
  filter {
    name   = "name"
    values = ["Rocky-9-EC2-Base-9.*x86_64*"]
  }
}

resource "aws_instance" "rocky9_nodes" {
  count                  = 3
  ami                    = data.aws_ami.rocky9.id
  instance_type          = "t3.micro"
  key_name               = "awx-lab-key"
  subnet_id              = aws_subnet.public_sub.id
  vpc_security_group_ids = [aws_security_group.web_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2_profile.name

  tags = {
    Name = "awx-rocky9-node-${count.index + 1}"
    Env  = "aws-lab"
    OS   = "rocky9"
  }
}

output "rocky9_public_ips" {
  value = aws_instance.rocky9_nodes[*].public_ip
}
