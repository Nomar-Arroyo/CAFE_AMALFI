import test from 'node:test';
import assert from 'node:assert/strict';
import { summarizeTestRun } from '../scripts/local-validate.mjs';

const tap = '# tests 29\n# pass 29\n# fail 0\n# skipped 0\n';
const run = (stdout, status = 0, stderr = '') => summarizeTestRun({ stdout, stderr, status });

for (const newline of ['\n', '\r\n']) {
  test(`reads complete TAP with ${newline === '\n' ? 'LF' : 'CRLF'}`, () => {
    assert.deepEqual(run(tap.replaceAll('\n', newline)), {
      exitCode: 0, tests: 29, pass: 29, fail: 0, skipped: 0,
    });
  });
}

test('reads additional suite counts independently', () => {
  assert.equal(run(tap.replaceAll('29', '8')).pass, 8);
});
test('retains subprocess failure', () => {
  assert.equal(run(tap, 1).exitCode, 1);
});
test('retains absent subprocess status', () => {
  assert.equal(run(tap, null).exitCode, null);
});
test('retains failure and omission counts', () => {
  assert.deepEqual(run('# tests 29\n# pass 27\n# fail 1\n# skipped 1\n', 1), {
    exitCode: 1, tests: 29, pass: 27, fail: 1, skipped: 1,
  });
});
test('non-TAP reporter is not interpreted as zero failures', () => {
  assert.deepEqual(run('tests 29\npass 29\nfail 0\nskipped 0\n'), {
    exitCode: 0, tests: null, pass: null, fail: null, skipped: null,
  });
});
test('can read complete TAP from stderr', () => {
  assert.equal(run('', 0, tap).pass, 29);
});

for (const label of ['tests', 'pass', 'fail', 'skipped']) {
  test(`missing ${label} is unknown, not an inferred zero`, () => {
    assert.equal(run(tap.replace(new RegExp(`# ${label} \\d+\\n`), ''))[label], null);
  });
  test(`duplicate ${label} is ambiguous`, () => {
    assert.equal(run(tap + `# ${label} 0\n`)[label], null);
  });
}

test('malformed or embedded counters are not accepted', () => {
  assert.deepEqual(run('# tests -1\n# pass 29 extra\nnot # fail 0\n# skipped x\n'), {
    exitCode: 0, tests: null, pass: null, fail: null, skipped: null,
  });
});
