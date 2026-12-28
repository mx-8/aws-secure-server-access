# aws stockholm
variable "region" {
  type    = string
  default = "eu-north-1"
}

# aws cli profile terraform signs in with
variable "aws_profile" {
  type    = string
  default = "lab"
}

# prefix
variable "project_name" {
  type    = string
  default = "secure-lab"
}
