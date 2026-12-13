#!/usr/bin/env python3
"""Exercise the image tags, labels, and prune command. Docker is replaced by a fake, so no image is ever removed."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
IMAGE_NAME = 'nucleodev/wp-runtime'

FAKE_DOCKER = '''#!/usr/bin/env bash
echo "$*" >>"$FAKE_DIR/calls"
case "$1 $2" in
    "image ls") jq -r '.[].Id' "$FAKE_DIR/images.json" ;;
    "image inspect") cat "$FAKE_DIR/images.json" ;;
    "container ls") jq -r '.[].Id' "$FAKE_DIR/containers.json" ;;
    "container inspect") cat "$FAKE_DIR/containers.json" ;;
    "image rm" | "container rm") [[ "$*" != *"${FAKE_FAIL:-no-failure}"* ]] ;;
    *) exit 99 ;;
esac
'''


def image(image_id, version, *tags, created='2026-01-01T00:00:00Z'):
    return {'Id': f'sha256:{image_id}', 'Created': created, 'Size': 1290000000, 'RepoTags': list(tags),
            'Config': {'Labels': {'org.opencontainers.image.version': version}}}


def container(name, image_id, status):
    return {'Id': f'id-{name}', 'Name': f'/{name}', 'Image': f'sha256:{image_id}', 'State': {'Status': status},
            'Config': {'Labels': {'com.docker.compose.project': f'project-{name}'}}}


class PruneTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        docker = self.dir / 'docker'
        docker.write_text(FAKE_DOCKER)
        docker.chmod(0o755)

    def prune(self, images, containers=(), stdin='', fail=None, **flags):
        """Run the command and return (result, removal calls made to Docker)."""
        (self.dir / 'images.json').write_text(json.dumps(images))
        (self.dir / 'containers.json').write_text(json.dumps(list(containers)))
        (self.dir / 'calls').write_text('')
        env = {**os.environ, 'PATH': f'{self.dir}:{os.environ["PATH"]}', 'FAKE_DIR': str(self.dir),
               '_WPR_IMAGE_NAME': IMAGE_NAME, '_WPR_VERSION': '0.10.0',
               **{f'usage_{name}': 'true' for name in flags}}
        if fail:
            env['FAKE_FAIL'] = fail
        result = subprocess.run(
            ['bash', '-c', 'source "$1/lib/helpers.sh"; source "$1/lib/images.sh"; . "$1/commands/image/prune.sh"',
             '_', str(ROOT)], capture_output=True, text=True, env=env, input=stdin)
        calls = (self.dir / 'calls').read_text().splitlines()
        return result, [call for call in calls if ' rm ' in call]

    def test_default_removes_previous_and_untagged_images_only(self):
        result, removals = self.prune([
            image('old', '0.9.0', f'{IMAGE_NAME}:a'),
            image('current', '0.10.0', f'{IMAGE_NAME}:b'),
            image('newer', '0.11.0', f'{IMAGE_NAME}:c'),
            image('replaced', '0.10.0'),
        ], yes=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertCountEqual(removals, [f'image rm {IMAGE_NAME}:a', 'image rm sha256:replaced'])

    def test_all_includes_current_version(self):
        _, removals = self.prune([image('current', '0.10.0', f'{IMAGE_NAME}:b')], yes=True, all=True)
        self.assertEqual(removals, [f'image rm {IMAGE_NAME}:b'])

    def test_images_from_other_repositories_are_ignored(self):
        _, removals = self.prune([
            image('derived', '0.1.0', 'company/app:1'),
            image('similar', '0.1.0', 'other-nucleodev/wp-runtime:1'),
            image('shared', '0.1.0', f'{IMAGE_NAME}:a', 'company/app:2'),
            image('registry', '0.1.0', f'localhost:5000/{IMAGE_NAME}:a'),
        ], yes=True, all=True, force=True)
        self.assertEqual(removals, [f'image rm localhost:5000/{IMAGE_NAME}:a'])

    def test_every_tag_is_removed(self):
        _, removals = self.prune([image('old', '0.9.0', f'{IMAGE_NAME}:a', f'{IMAGE_NAME}:b')], yes=True)
        self.assertEqual(removals, [f'image rm {IMAGE_NAME}:a {IMAGE_NAME}:b'])

    def test_images_in_use_are_kept(self):
        result, removals = self.prune(
            [image('stopped', '0.9.0'), image('running', '0.9.0')],
            [container('one', 'stopped', 'exited'), container('two', 'running', 'running')], yes=True)
        self.assertEqual(removals, [])
        self.assertIn('one [projeto project-one]', result.stdout)
        self.assertIn('two [projeto project-two]', result.stdout)

    def test_force_removes_stopped_but_never_active_containers(self):
        _, removals = self.prune(
            [image('stopped', '0.9.0'), image('mixed', '0.9.0'), image('paused', '0.9.0')],
            [container('one', 'stopped', 'exited'), container('two', 'mixed', 'exited'),
             container('three', 'mixed', 'running'), container('four', 'paused', 'paused')],
            yes=True, all=True, force=True)
        self.assertEqual(removals, ['container rm id-one', 'image rm sha256:stopped'])

    def test_image_is_kept_when_its_container_cannot_be_removed(self):
        result, removals = self.prune(
            [image('first', '0.8.0'), image('second', '0.9.0', created='2026-02-01T00:00:00Z')],
            [container('one', 'first', 'exited')], yes=True, force=True, fail='id-one')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(removals, ['container rm id-one', 'image rm sha256:second'])

    def test_nothing_is_removed_without_confirmation(self):
        images = [image('old', '0.9.0')]
        for stdin in ('', 'n\n', '\n'):
            result, removals = self.prune(images, stdin=stdin)
            self.assertEqual((result.returncode, removals), (0, []))
        self.assertEqual(self.prune(images, stdin='y\n')[1], ['image rm sha256:old'])

    def test_dry_run_wins_over_yes(self):
        result, removals = self.prune([image('old', '0.9.0')], yes=True, dry_run=True)
        self.assertIn('old', result.stdout)
        self.assertEqual(removals, [])

    def test_no_images(self):
        result, removals = self.prune([], yes=True)
        self.assertEqual((result.returncode, removals), (0, []))


class BuildTests(unittest.TestCase):
    def test_tag_suffixes(self):
        for environment, sqlsrv, expected in (
            ('release', 'false', 'php8.3-node22'), ('release', 'true', 'php8.3-node22-sqlsrv'),
            ('development', 'false', 'php8.3-node22-dev'), ('development', 'yes', 'php8.3-node22-sqlsrv-dev'),
        ):
            output = subprocess.run(
                ['bash', '-c', 'source "$1/lib/helpers.sh"; source "$1/lib/project.sh"; '
                               'generate_wpr_image_tag 8.3 22 "$2"', '_', str(ROOT), sqlsrv],
                capture_output=True, text=True, check=True, env={**os.environ, '_WPR_BUILD_ENVIRONMENT': environment})
            self.assertEqual(output.stdout.strip(), expected)

    def test_build_environment(self):
        with tempfile.TemporaryDirectory() as tmp:
            def detect():
                return subprocess.run(
                    ['bash', '-c', 'source "$1/lib/images.sh"; get_wpr_build_environment "$2"', '_', str(ROOT), tmp],
                    capture_output=True, text=True, check=True).stdout.strip()
            self.assertEqual(detect(), 'release')
            (Path(tmp) / '.git').write_text('gitdir: elsewhere\n')
            self.assertEqual(detect(), 'development')

    @unittest.skipUnless(shutil.which('docker') and subprocess.run(
        ['docker', 'buildx', 'version'], capture_output=True).returncode == 0, 'docker buildx is required')
    def test_build_arguments_and_labels(self):
        for configured, flag, installed, environment in (
            ('true', '', True, 'release'), ('false', '', False, 'development'), ('false', 'true', True, 'release'),
        ):
            env = {**os.environ, '_WPR_DIR': str(ROOT), '_WPR_IMAGE_NAME': IMAGE_NAME, '_WPR_VERSION': '0.10.0',
                   '_WPR_BUILD_ENVIRONMENT': environment, '_WPR_CONFIG_FILE': '', '_WPR_DEFAULT_CONFIG_FILE': '',
                   'WPR_RUNTIME__PHP_VERSION': '8.3', 'WPR_RUNTIME__NODE_VERSION': '22',
                   'WPR_RUNTIME__INCLUDE_SQLSRV': configured, 'usage_include_sqlsrv': flag,
                   'usage_build_args': '--print'}
            env.pop('WPR_RUNTIME__IMAGE_TAG', None)
            output = subprocess.run(
                ['bash', '-c', 'source "$1/lib/helpers.sh"; source "$1/lib/project.sh"; '
                               'requires_wpr_project() { :; }; load_wpr_runtime_env() { :; }; '
                               '. "$1/commands/image/build.sh"', '_', str(ROOT)],
                capture_output=True, text=True, env=env)
            self.assertEqual(output.returncode, 0, output.stderr)
            target = json.loads(output.stdout)['target']['wordpress']
            self.assertEqual(target['args']['INCLUDE_SQLSRV'], 'yes' if installed else 'no')
            expected = {'wp-runtime.php.version': '8.3', 'wp-runtime.node.version': '22'}
            if environment == 'development':
                expected['wp-runtime.build.environment'] = 'development'
            if installed:
                expected['wp-runtime.addon.sqlsrv'] = 'true'
            self.assertEqual(target['labels'], expected)


if __name__ == '__main__':
    unittest.main()
