// Runs terraform-report/post-comment.js against a fake GitHub client and prints what it did, as JSON.
// Usage: node post_comment_driver.js '<scenario json>'
//   scenario: { env: {COMMENT_PATH, MARKER, PR_NUMBER?}, issue: <number or null>, comments: [...], failList: bool }
const path = require('path');
const scenario = JSON.parse(process.argv[2]);
Object.assign(process.env, scenario.env);

const calls = [];
const notices = [];
const warnings = [];
const github = {
  paginate: async (fn, params) => {
    calls.push({ call: 'list', issue_number: params.issue_number });
    if (scenario.failList) throw new Error('Resource not accessible by integration');
    return scenario.comments || [];
  },
  rest: {
    issues: {
      listComments: () => {},
      createComment: async (p) => { calls.push({ call: 'create', issue_number: p.issue_number, body: p.body }); },
      updateComment: async (p) => { calls.push({ call: 'update', comment_id: p.comment_id, body: p.body }); },
    },
  },
};
const context = {
  repo: { owner: 'org', repo: 'repo' }, issue: { number: scenario.issue ?? undefined },
  serverUrl: 'https://github.com', runId: 4242,
};
const core = { notice: (m) => notices.push(m), warning: (m) => warnings.push(m) };

require(path.join(__dirname, '../../.github/actions/terraform-report/post-comment.js'))({ github, context, core })
  .then(() => console.log(JSON.stringify({ calls, notices, warnings })))
  .catch((e) => { console.log(JSON.stringify({ threw: e.message })); process.exit(1); });
