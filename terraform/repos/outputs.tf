output "imported_environments" {
  description = "The declared environments the plan imports because they already exist in GitHub (var.live_environments), with the import id of each. The tests read it."
  value       = local.import_ids
}

output "imported_deployment_policies" {
  description = "The declared deployment branch policies the plan imports because they already exist in GitHub (var.live_deployment_policies), with the import id of each. The tests read it."
  value       = local.import_policy_ids
}
