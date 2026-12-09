variable "resource_group_name" {
  description = "The name of the resource group."
  type        = string
}
variable "location" {
  description = "The Azure region for the resources."
  type        = string
}
variable "project_name" {
  description = "The name of the project."
  type        = string
}
variable "environment" {
  description = "The environment for the deployment (e.g., dev, prod)."
  type        = string
}
variable "subnet_ids" {
  description = "A map of subnet IDs for the database resources."
  type        = list(string)
}

variable "db_username_secret" {
  description = "The secret ID for the database username."
  type        = string
}
variable "db_password_secret" {
  description = "The secret ID for the database password."
  type        = string
}

variable "mssql_server_location" {
  description = "The location for the MSSQL server."
  type        = string
}
