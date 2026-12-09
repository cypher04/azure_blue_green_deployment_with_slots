variable "project_name" {
  description = "The name of the project."
  type        = string
}

variable "environment" {
  description = "The environment of the project (e.g., dev, staging, prod)."
  type        = string
}

variable "location" {
  description = "The location/region of the resources."
  type        = string
}

variable "resource_group" {
  description = "The name of the resource group."
  type        = string
}

variable "user_assigned_identity_id" {
  description = "The ID of the user-assigned managed identity."
  type        = string
}

variable "subnet_ids" {
  description = "A map of subnet IDs for the application gateway."
  type        = map(string)
}

variable "public_ip_id" {
  description = "The ID of the public IP address for the application gateway frontend."
  type        = string
}

variable "fqdn" {
  description = "The fully qualified domain name for the backend pool."
  type        = string
}