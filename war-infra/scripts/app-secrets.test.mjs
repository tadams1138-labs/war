import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const environments = ['staging', 'production'];
const block = (source, header) => {
  const start = source.indexOf(header);
  assert.notEqual(start, -1, `missing ${header}`);
  return source.slice(start, source.indexOf('\n}', start) + 2);
};
const job = (workflow, name) => {
  const start = workflow.indexOf(`\n  ${name}:\n`);
  assert.notEqual(start, -1, `missing job ${name}`);
  const next = workflow.slice(start + 1).search(/\n {2}[a-z][a-z-]*:\n/);
  return next === -1 ? workflow.slice(start) : workflow.slice(start, start + 1 + next);
};

test('each environment root generates the app secrets and exposes them as sensitive outputs', () => {
  // Arrange
  const roots = environments.map((env) => read(`terraform/envs/${env}/main.tf`));
  const lockFiles = environments.map((env) => read(`terraform/envs/${env}/.terraform.lock.hcl`));

  // Act
  const passwords = roots.map((root) => ['jwt_secret', 'internal_task_token'].map((name) => block(root, `resource "random_password" "${name}"`)));
  const outputs = roots.map((root) => ['jwt_secret', 'internal_task_token'].map((name) => block(root, `output "${name}"`)));

  // Assert
  for (const root of roots) {
    assert.match(root, /random\s*= \{ source = "hashicorp\/random"/);
    assert.doesNotMatch(root, /variable "internal_task_token"/);
    assert.match(block(root, 'module "scheduler"'), /internal_task_token\s*= random_password\.internal_task_token\.result/);
  }
  for (const password of passwords.flat()) {
    assert.match(password, /length\s*= 48/);
    assert.match(password, /special\s*= false/);
  }
  outputs.flat().forEach((output, index) => {
    const name = index % 2 === 0 ? 'jwt_secret' : 'internal_task_token';
    assert.match(output, new RegExp(`value\\s*= random_password\\.${name}\\.result`));
    assert.match(output, /sensitive\s*= true/);
  });
  for (const lockFile of lockFiles) {
    assert.match(lockFile, /provider "registry.terraform.io\/hashicorp\/random"/);
  }
});

test('the pipelines take the app secrets from Terraform state, not from GitHub secrets', () => {
  // Arrange
  const infra = read('../.github/workflows/infra.yml');
  const app = read('../.github/workflows/app.yml');

  // Act
  const deployJobs = environments.map((env) => [env, job(app, `deploy-app-${env}`)]);

  // Assert
  assert.doesNotMatch(infra, /INTERNAL_TASK_TOKEN|internal_task_token/);
  assert.doesNotMatch(app, /secrets\.(JWT_SECRET|INTERNAL_TASK_TOKEN)/);
  for (const [env, deploy] of deployJobs) {
    assert.match(deploy, /AWS_ACCESS_KEY_ID: \$\{\{ vars\.TF_STATE_R2_ACCESS_KEY_ID \}\}/);
    assert.match(deploy, /AWS_SECRET_ACCESS_KEY: \$\{\{ secrets\.TF_STATE_R2_SECRET_ACCESS_KEY \}\}/);
    assert.match(deploy, /AWS_ENDPOINT_URL_S3:/);
    assert.match(deploy, /terraform_wrapper: false/);
    assert.match(deploy, new RegExp(`terraform -chdir=war-infra/terraform/envs/${env} init`));
    assert.match(deploy, new RegExp(`war-infra/scripts/with-app-secrets\\.sh war-infra/terraform/envs/${env} \\\\\\s+war-infra/scripts/render-spec\\.sh war-infra/platform/${env}\\.yaml`));
  }
});
