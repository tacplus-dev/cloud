# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0

variable "project" {
  description = "The project it serves: its networks alone reach it (they need Private Google Access)."
  type        = string
}

variable "region" {
  description = "Its region, and its bucket's."
  type        = string
}

variable "name" {
  description = "The service's name, its account's, and its bucket's after the project's ID."
  type        = string
  default     = "crates"
}

variable "image" {
  description = "The official nginx image, by digest (modules/settings crates_cache)."
  type        = string
  validation {
    condition     = can(regex("^[^[:space:]@]+@sha256:[0-9a-f]{64}$", var.image))
    error_message = "The proxy's image is not an image by digest."
  }
}

variable "days" {
  description = "Days a crate stays in the bucket after it was stored."
  type        = number
  validation {
    condition     = var.days >= 1 && floor(var.days) == var.days
    error_message = "The crates' days are not a whole number of 1 or more."
  }
}

variable "max_instances" {
  description = "Its most instances; it scales to zero."
  type        = number
  validation {
    condition     = var.max_instances >= 1 && floor(var.max_instances) == var.max_instances
    error_message = "The proxy's max_instances is not a whole number of 1 or more."
  }
}
