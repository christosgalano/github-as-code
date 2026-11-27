output "imported_environments" {
  description = "The declared environments the plan imports because they already exist in GitHub (var.live_environments), with the import id of each. The tests read it."
  value       = local.import_ids
}

output "imported_deployment_policies" {
  description = "The declared deployment branch policies the plan imports because they already exist in GitHub (var.live_deployment_policies), with the import id of each. The tests read it."
  value       = local.import_policy_ids
}

output "imported_rulesets" {
  description = "The repository rulesets the plan takes over because a file's merge block names one (merge.ruleset_id), with the import id of each. The tests read it."
  value       = local.import_ruleset_ids
}
