import { readdirSync, readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import test from 'node:test';
import { unscopedSecretUses } from './secret-scope.mjs';

const workflowsDir = new URL('../workflows/', import.meta.url);

test('a job with an environment may use secrets', () => {
  // Arrange
  const workflow = [
    'jobs:',
    '  deploy:',
    '    environment: staging',
    '    steps:',
    '      - run: echo "${{ secrets.TOKEN }}"',
  ].join('\n');
  // Act
  const uses = unscopedSecretUses(workflow);
  // Assert
  assert.deepEqual(uses, []);
});

test('a job without an environment may not use secrets', () => {
  // Arrange
  const workflow = [
    'jobs:',
    '  build:',
    '    steps:',
    '      - run: echo "${{ secrets.TOKEN }}"',
    '  deploy:',
    '    environment:',
    '      name: staging',
    '    steps:',
    '      - run: echo "${{ secrets.OTHER }}"',
  ].join('\n');
  // Act
  const uses = unscopedSecretUses(workflow);
  // Assert
  assert.deepEqual(uses, [{ job: 'build', line: 4, text: '- run: echo "${{ secrets.TOKEN }}"' }]);
});

test('workflow-level secrets reach every job, so they are never allowed', () => {
  // Arrange
  const workflow = [
    'env:',
    '  TOKEN: ${{ secrets.TOKEN }}',
    'jobs:',
    '  deploy:',
    '    environment: staging',
  ].join('\n');
  // Act
  const uses = unscopedSecretUses(workflow);
  // Assert
  assert.deepEqual(uses, [{ job: '(workflow)', line: 2, text: 'TOKEN: ${{ secrets.TOKEN }}' }]);
});

test('GITHUB_TOKEN and comments are not secret uses', () => {
  // Arrange
  const workflow = [
    '# secrets.TOKEN is only described here',
    'jobs:',
    '  build:',
    '    steps:',
    '      # uses secrets.TOKEN? no',
    '      - run: gh pr view',
    '        env:',
    '          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}',
  ].join('\n');
  // Act
  const uses = unscopedSecretUses(workflow);
  // Assert
  assert.deepEqual(uses, []);
});

test('a file name ending in secrets is not a secret use', () => {
  // Arrange
  const workflow = [
    'jobs:',
    '  test:',
    '    steps:',
    '      - run: node --test scripts/app-secrets.test.mjs',
  ].join('\n');
  // Act
  const uses = unscopedSecretUses(workflow);
  // Assert
  assert.deepEqual(uses, []);
});

test('bracket syntax is caught too', () => {
  // Arrange
  const workflow = [
    'jobs:',
    '  build:',
    '    steps:',
    "      - run: echo \"${{ secrets['TOKEN'] }}\"",
  ].join('\n');
  // Act
  const uses = unscopedSecretUses(workflow);
  // Assert
  assert.equal(uses.length, 1);
});

test('every workflow uses secrets only in jobs that run in a GitHub Environment', () => {
  // Arrange
  const files = readdirSync(workflowsDir).filter((name) => /\.ya?ml$/.test(name));
  // Act
  const uses = files.flatMap((name) =>
    unscopedSecretUses(readFileSync(new URL(name, workflowsDir), 'utf8')).map((use) => ({ file: name, ...use })),
  );
  // Assert
  assert.ok(files.length > 0);
  assert.deepEqual(uses, []);
});
