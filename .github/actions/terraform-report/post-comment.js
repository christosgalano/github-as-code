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
  // The renderers keep a comment within 60,000 bytes; a comment over 65,536 characters is refused, so a body that is
  // still too long (a different producer, a bug) is replaced whole, never cut inside its Markup.
  const limit = 60000;
  if (Buffer.byteLength(body, 'utf8') > limit) {
    const lines = body.split('\n');
    const head = lines.filter((l, i) => i === 0 || /^#{1,6} /.test(l)).slice(0, 2).join('\n');
    const run = `${context.serverUrl || 'https://github.com'}/${context.repo.owner}/${context.repo.repo}/actions/runs/${context.runId}`;
    body = `${head}\n\nThe report is too long for a comment (${Buffer.byteLength(body, 'utf8')} bytes, the limit is ${limit}). `
      + (context.runId ? `The job summary of the [workflow run](${run}) has all of it.\n` : 'The job summary of the workflow run has all of it.\n');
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
