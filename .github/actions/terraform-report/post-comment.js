// Posts or updates the sticky pull request comment for a Terraform report. Loaded by the report, plan and apply
// actions through actions/github-script, so the three share one implementation.
//
// In: env COMMENT_PATH (the capped report), MARKER (first line of the comment, identifies it for updates) and, when
// the event is not a pull request, PR_NUMBER (from find-pr.sh; empty means there is no pull request to comment on).
module.exports = async ({ github, context, core }) => {
  const fs = require('fs');
  const issueNumber = Number(process.env.PR_NUMBER) || context.issue.number;
  if (!issueNumber) {
    core.notice('No pull request to comment on; the job summary has the report.');
    return;
  }
  let body = fs.readFileSync(process.env.COMMENT_PATH, 'utf8');
  // Last resort: the report is already capped, but a comment over 65,536 characters is refused.
  if (body.length > 64000) {
    body = body.slice(0, 63000) + '\n```\n</details>\n\n_Cut: too long for a comment. The job summary of the workflow run has all of it._\n';
  }
  try {
    const comments = await github.paginate(github.rest.issues.listComments, {
      ...context.repo,
      issue_number: issueNumber,
      per_page: 100,
    });
    const existing = comments.find((c) => c.user.type === 'Bot' && c.body.startsWith(process.env.MARKER));
    if (existing) {
      await github.rest.issues.updateComment({ ...context.repo, comment_id: existing.id, body });
    } else {
      await github.rest.issues.createComment({ ...context.repo, issue_number: issueNumber, body });
    }
  } catch (error) {
    // A token that cannot write comments (a fork, missing pull-requests: write) must not fail the run: the job
    // summary already has the report.
    core.warning(`Could not post the pull request comment: ${error.message}`);
  }
};
