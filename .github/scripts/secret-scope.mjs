// Repository secrets are readable by a workflow on any branch. Environment secrets
// are readable only by a job that names an environment whose deployment branch
// policy admits the run. So every secret lives in an environment, and a job that
// reads one must name it.
//
// A line scan rather than a YAML parser keeps this free of dependencies; it relies
// on the two-space indentation every workflow here uses.

const SECRET = /(?<![\w-])secrets(\.(?!GITHUB_TOKEN\b)[A-Za-z_]|\[)/;
const TOP_LEVEL_KEY = /^[A-Za-z_][\w-]*:/;
const JOB_KEY = /^ {2}([A-Za-z_][\w-]*):/;
const JOB_ENVIRONMENT = /^ {4}environment:/;

function blocksOf(workflow) {
  const workflowBlock = { job: '(workflow)', lines: [] };
  const blocks = [workflowBlock];
  let current = workflowBlock;
  let inJobs = false;
  workflow.split('\n').forEach((text, index) => {
    if (TOP_LEVEL_KEY.test(text)) {
      inJobs = text.startsWith('jobs:');
      current = workflowBlock;
    } else if (inJobs && JOB_KEY.test(text)) {
      current = { job: text.match(JOB_KEY)[1], lines: [] };
      blocks.push(current);
    }
    current.lines.push({ number: index + 1, text });
  });
  return blocks;
}

const namesEnvironment = (block) => block.lines.some(({ text }) => JOB_ENVIRONMENT.test(text));

const secretUses = (block) =>
  block.lines
    .filter(({ text }) => !text.trim().startsWith('#') && SECRET.test(text))
    .map(({ number, text }) => ({ job: block.job, line: number, text: text.trim() }));

export function unscopedSecretUses(workflow) {
  return blocksOf(workflow)
    .filter((block) => !namesEnvironment(block))
    .flatMap(secretUses);
}
