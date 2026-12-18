variable "organization" {
    type = string 
    description = "Company or organization name to be applied to naming convention / prefix"
    default = "msft"
}

variable "environment" {
    type = string
    description = "Environment to be deployed to"
    default = "dev"
}

variable "location" {
    type = string
    description = "Geographic region to be deployed"
    default = "eastus2"
}

variable "region" {
    type = string
    description = "Geographic region to be deployed but displayed in abbreviated version"
    default = "eus2"
}

variable "tenant_id" {
    type = string 
    description = "Alphanumeric string that serves as UUID to tenant on Azure"
    sensitive = true
}

variable "subscription_id" {
    type = string
    description = "alphanumeric string denoting the subscription UUID"
    sensitive = true
}

variable "object_id" {
    type = string 
    description = "alphanumeric string denoting the object id"
    sensitive = true
}