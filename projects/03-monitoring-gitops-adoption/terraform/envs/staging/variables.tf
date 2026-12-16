variable "revision" {
  description = "Git branch Argo CD follows in staging. `make up` will pass the current branch."
  type        = string
  default     = "main"
}
