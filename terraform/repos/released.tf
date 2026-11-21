# Releasing environments from state without deleting them (docs/operations/release-from-state.md). Removing an instance from a
# for_each plans its deletion, so a release moves the instance to a `released` address first, and a whole-resource `removed` block
# with destroy = false then stops managing everything at that address. These blocks are the standing half and hold nothing until a
# release uses them: with no instance at their addresses they change nothing. The other half is added with each release, in its own pull
# request, and removed again in the next:
#
#   moved {
#     from = github_repository_environment.this["<repository>/<environment>"]
#     to   = github_repository_environment.released["<repository>/<environment>"]
#   }
#
# and one more for each of its deployment branch policies, which would otherwise be destroyed with the environment's key:
#
#   moved {
#     from = github_repository_environment_deployment_policy.this["<repository>/<environment>/<pattern>"]
#     to   = github_repository_environment_deployment_policy.released["<repository>/<environment>/<pattern>"]
#   }
#
# For a repository that is renamed in GitHub first, a `moved` block of the same shape renames the instances of each resource
# (docs/operations/rename-a-repository.md). Read the plan: every released instance must say it is no longer managed and will not
# be destroyed. Any destroy or replace of an environment or one of its branch policies is a stop, and the repos plan gate refuses it.
removed {
  from = github_repository_environment.released

  lifecycle {
    destroy = false
  }
}

removed {
  from = github_repository_environment_deployment_policy.released

  lifecycle {
    destroy = false
  }
}
