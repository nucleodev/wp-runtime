#!/usr/bin/env python3
"""Exercise the runtime settings passed to the containers (load_wpr_runtime_env)."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = '''
source "$1/lib/helpers.sh"; source "$1/lib/project.sh"; source "$1/lib/manifest.sh"
load_wpr_runtime_env "$_WPR_CONFIG_FILE" "$1/configs/defaults.yml" || exit
printf '%s\\n' "$WPR_RUNTIME__TIMEZONE" "$WPR_RUNTIME__LOCALE" "$WPR_RUNTIME__IMAGE_TAG"
'''


class RuntimeEnvTests(unittest.TestCase):
    def load(self, project, override=None):
        with tempfile.TemporaryDirectory() as tmp:
            config = Path(tmp) / 'wp-runtime.yml'
            config.write_text(project)
            override_file = Path(tmp) / 'wp-runtime.override.yml'
            if override is not None:
                override_file.write_text(override)
            env = {name: value for name, value in os.environ.items() if not name.startswith(('WPR_', '_WPR_', '__WPR_'))}
            env.update(_WPR_PROJECT_ROOT=tmp, _WPR_CONFIG_FILE=str(config),
                       _WPR_CONFIG_OVERRIDE_FILE=str(override_file) if override is not None else '')
            result = subprocess.run(['bash', '-c', SCRIPT, '_', str(ROOT)], capture_output=True, text=True, env=env)
            self.assertEqual(result.returncode, 0, result.stderr)
            return result.stdout.splitlines()

    def test_defaults_are_neutral(self):
        self.assertEqual(self.load('project: {kind: theme, slug: demo}\n'), ['UTC', 'en_US.UTF-8', 'php8.3-node22'])

    def test_project_and_override_values_do_not_change_the_image_tag(self):
        values = self.load('runtime: {timezone: America/Sao_Paulo, locale: pt_BR.UTF-8}\n',
                           'runtime: {timezone: Europe/Lisbon}\n')
        self.assertEqual(values, ['Europe/Lisbon', 'pt_BR.UTF-8', 'php8.3-node22'])


if __name__ == '__main__':
    unittest.main()
