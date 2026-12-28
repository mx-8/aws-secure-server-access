# amazon linux 2023 image
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

# the role the server uses to talk to session manager
resource "aws_iam_role" "ssm" {
  name = "${var.project_name}-ec2-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# aws-managed baseline policy for session manager (a custom policy could be tighter)
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# wrapper attaches the role to the server
resource "aws_iam_instance_profile" "ssm" {
  name = "${var.project_name}-ec2-ssm-profile"
  role = aws_iam_role.ssm.name
}

# server firewall, no inbound rules only outbound HTTPS to the endpoints
resource "aws_security_group" "server" {
  name        = "${var.project_name}-server-sg"
  description = "No inbound access. Outbound HTTPS to VPC endpoints only"
  vpc_id      = aws_vpc.main.id

  egress {
    description = "HTTPS to VPC endpoints"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [aws_vpc.main.cidr_block]
  }
}

# the server
resource "aws_instance" "server" {
  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.server.id]
  iam_instance_profile        = aws_iam_instance_profile.ssm.name
  associate_public_ip_address = false

  # require IMDSv2
  metadata_options {
    http_tokens = "required"
  }

  # encrypt disk
  root_block_device {
    encrypted = true
  }

  tags = { Name = "${var.project_name}-server" }

  # builds the endpoints first so the server can register with sm
  depends_on = [aws_vpc_endpoint.ssm]
}
