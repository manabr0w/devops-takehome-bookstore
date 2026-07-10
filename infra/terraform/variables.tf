variable "region" {
  type    = string
  default = "us-east-1"
}

variable "allowed_db_cidr_blocks" {
  type        = list(string)
  description = "CIDR blocks allowed to access the database"
}

variable "vpc_id" {
  type        = string
  description = "VPC where db running"
}
