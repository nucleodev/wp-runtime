#!/usr/bin/env python3
"""Exercise release decisions without calling GitHub or changing refs."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / '.github/scripts/check-release.sh'


class ReleaseDecisionTests(unittest.TestCase):
    def run_decision(self, releases, tag_status='missing', gh_fail=False, pages=None):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            (root / 'gh').write_text('#!/bin/sh\n[ "$GH_FAIL" = 1 ] && exit 1\nprintf "%s\\n" "$RELEASES"\n')
            (root / 'git').write_text('''#!/bin/sh
case "$1" in
  check-ref-format) exit 0 ;;
  rev-parse) printf 'abc123\\n' ;;
  ls-remote)
    case "$TAG_STATUS" in
      missing) exit 2 ;;
      failure) exit 128 ;;
      same) printf 'abc123\\trefs/tags/v1.2.3\\n' ;;
      different) printf 'def456\\trefs/tags/v1.2.3\\n' ;;
      annotated) printf 'tagobj\\trefs/tags/v1.2.3\\nabc123\\trefs/tags/v1.2.3^{}\\n' ;;
    esac ;;
  *) exit 99 ;;
esac
''')
            for command in ('gh', 'git'):
                (root / command).chmod(0o755)
            out = root / 'output'
            out.touch()
            env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ['PATH'],
                       GITHUB_OUTPUT=str(out), GITHUB_REPOSITORY='owner/repo',
                       TAG='v1.2.3', RELEASES=json.dumps([releases] if pages is None else pages), TAG_STATUS=tag_status,
                       GH_FAIL='1' if gh_fail else '0')
            proc = subprocess.run(['bash', str(SCRIPT)], env=env, capture_output=True, text=True)
            return proc, out.read_text()

    def test_new_version_creates_draft(self):
        proc, output = self.run_decision([])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('create_draft=true', output)

    def test_existing_draft_is_updated_without_tag(self):
        proc, output = self.run_decision([{'tag_name': 'v1.2.3', 'draft': True, 'prerelease': False}])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('create_draft=true', output)

    def test_draft_tag_must_match_packaged_commit(self):
        release = [{'tag_name': 'v1.2.3', 'draft': True, 'prerelease': False}]
        for state, expected in [('same', 0), ('annotated', 0), ('different', 1)]:
            with self.subTest(state=state):
                proc, _ = self.run_decision(release, state)
                self.assertEqual(proc.returncode == 0, expected == 0, proc.stderr)

    def test_published_stable_is_skipped(self):
        proc, output = self.run_decision([{'tag_name': 'v1.2.3', 'draft': False, 'prerelease': False}], 'same')
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('create_draft=false', output)

    def test_orphan_tag_fails(self):
        proc, _ = self.run_decision([], 'same')
        self.assertNotEqual(proc.returncode, 0)

    def test_published_prerelease_fails(self):
        proc, _ = self.run_decision([{'tag_name': 'v1.2.3', 'draft': False, 'prerelease': True}], 'same')
        self.assertNotEqual(proc.returncode, 0)

    def test_github_and_git_errors_fail(self):
        for tag_status, gh_fail in [('missing', True), ('failure', False)]:
            with self.subTest(tag_status=tag_status, gh_fail=gh_fail):
                proc, _ = self.run_decision([], tag_status=tag_status, gh_fail=gh_fail)
                self.assertNotEqual(proc.returncode, 0)

    def test_duplicate_release_fails(self):
        entry = {'tag_name': 'v1.2.3', 'draft': True, 'prerelease': False}
        proc, _ = self.run_decision([entry, entry])
        self.assertNotEqual(proc.returncode, 0)

    def test_paginated_draft_is_found(self):
        pages = [[{'tag_name': 'v0.1.0', 'draft': False, 'prerelease': False}],
                 [{'tag_name': 'v1.2.3', 'draft': True, 'prerelease': False}]]
        proc, output = self.run_decision([], pages=pages)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('create_draft=true', output)

    def test_malformed_response_fails(self):
        proc, _ = self.run_decision([], pages={'message': 'Not Found'})
        self.assertNotEqual(proc.returncode, 0)


if __name__ == '__main__':
    unittest.main()
