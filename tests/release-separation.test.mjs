import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const workflow = await readFile(new URL('../.github/workflows/deploy-preview.yml', import.meta.url), 'utf8');

function deployPolicy(event, ref) {
  const match = workflow.match(/^    if: (.+)$/m);
  assert.ok(match, 'deploy job must have an explicit event/ref gate');
  const clauses = match[1].split(' && ').map((part) => part.trim());
  assert.deepEqual(clauses, [
    "github.event_name == 'workflow_dispatch'",
    "github.ref == 'refs/heads/main'",
  ]);
  return event === 'workflow_dispatch' && ref === 'refs/heads/main';
}

test('manual dispatch from main is the sole ORG deployment path', () => {
  assert.equal(deployPolicy('workflow_dispatch', 'refs/heads/main'), true);
  assert.match(workflow, /environment:\n\s+name: github-pages/);
  assert.match(workflow, /uses: actions\/deploy-pages@v4/);
  assert.match(workflow, /build:\n    permissions:\n      contents: read\n      pages: read/);
  assert.match(workflow, /deploy:[\s\S]*?permissions:\n      contents: read\n      pages: write\n      id-token: write/);
  assert.doesNotMatch(workflow.match(/^permissions:[\s\S]*?^concurrency:/m)?.[0] || '', /pages: write|id-token: write/);
});

test('ordinary merges, PRs, and manual dispatch from another branch cannot publish ORG', () => {
  assert.equal(deployPolicy('push', 'refs/heads/main'), false);
  assert.equal(deployPolicy('pull_request', 'refs/heads/main'), false);
  assert.equal(deployPolicy('workflow_dispatch', 'refs/heads/stability/work14-r02'), false);
});
