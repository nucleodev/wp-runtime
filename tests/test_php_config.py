#!/usr/bin/env python3
"""Exercise the PHP configuration resolution (lib/php.sh) and the PHP-FPM pool generator."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHP_LIB = ROOT / 'lib/php.sh'
DEFAULTS = ROOT / 'configs/defaults.yml'
FPM_GENERATOR = ROOT / 'docker/rootfs/usr/local/bin/wp-runtime-generate-fpm-conf.sh'
IMAGE_FALLBACK_INI = ROOT / 'docker/rootfs/usr/local/etc/php/conf.d/zz-wp-runtime.ini'

MIB = 1024 * 1024
UNITS = {'': 1, 'K': 1024, 'M': MIB, 'G': 1024 * MIB}


def to_bytes(size):
    match = re.fullmatch(r'(\d+)([KMG]?)', size)
    if match is None:
        raise ValueError(f'Invalid size: {size!r}')
    number, unit = match.groups()
    return int(number) * UNITS[unit]


def upload_body_size(file_size):
    """Size of a WordPress media upload body (async-upload.php) that carries a file of file_size bytes."""
    boundary = '----WebKitFormBoundary7MA4YWxkTrZu0gW'
    filename = 'a-file-with-a-reasonably-long-name.zip'
    fields = {'name': filename, 'action': 'upload-attachment', '_wpnonce': '0123456789', 'post_id': '0'}
    head = ''.join(f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'
                   for name, value in fields.items())
    head += (f'--{boundary}\r\nContent-Disposition: form-data; name="async-upload"; filename="{filename}"\r\n'
             'Content-Type: application/zip\r\n\r\n')
    tail = f'\r\n--{boundary}--\r\n'
    return len(head.encode()) + file_size + len(tail.encode())


def ini_directives(text):
    return [line for line in text.splitlines() if line and not line.startswith(';')]


class PhpConfigTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)

    def run_resolve(self, project=None, override=None):
        config = self.dir / 'wp-runtime.yml'
        config.write_text(project if project is not None else 'project: {kind: theme, slug: demo}\n')
        override_path = ''
        if override is not None:
            override_file = self.dir / 'wp-runtime.override.yml'
            override_file.write_text(override)
            override_path = str(override_file)
        return subprocess.run(
            ['bash', '-c', 'source "$1" && resolve_wpr_php_json "$2" "$3" "$4"', '_',
             str(PHP_LIB), str(config), override_path, str(DEFAULTS)],
            capture_output=True, text=True,
        )

    def resolve(self, project=None, override=None):
        """Return (resolved json, stderr); fails the test when the configuration is rejected."""
        result = self.run_resolve(project, override)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout), result.stderr

    def reject(self, project=None, override=None):
        """Return stderr; fails the test when the configuration is accepted."""
        result = self.run_resolve(project, override)
        self.assertNotEqual(result.returncode, 0, 'configuration should have been rejected')
        self.assertEqual(result.stdout, '')
        return result.stderr

    def write_ini(self, effective):
        manifest = self.dir / 'manifest.json'
        manifest.write_text(json.dumps({'php_effective': effective}))
        output = self.dir / 'php/zz-wp-runtime.ini'
        subprocess.run(['bash', '-c', 'source "$1" && write_wpr_php_ini "$2" "$3"', '_',
                        str(PHP_LIB), str(manifest), str(output)], check=True)
        return output.read_text()


class DefaultsTests(PhpConfigTestCase):
    def test_defaults_keep_previous_effective_values(self):
        data, stderr = self.resolve()
        self.assertEqual(stderr, '')
        self.assertEqual(data['effective'], {
            'ini': {
                'memory_limit': '128M',
                'upload_max_filesize': '64M',
                'post_max_size': '96M',
                'max_execution_time': 90,
                'max_input_time': 60,
                'max_input_vars': 2000,
                'display_errors': False,
            },
            'fpm': {
                'avg_mem_per_child_mb': 64,
                'request_terminate_timeout': 95,
                'pm': {'max_requests': 1000},
            },
        })
        self.assertEqual(data['nginx'], {'client_max_body_size': '96M', 'fastcgi_read_timeout': '100s'})

    def test_defaults_resolve_without_project_file(self):
        result = subprocess.run(
            ['bash', '-c', 'source "$1" && resolve_wpr_php_json "" "" "$2"', '_', str(PHP_LIB), str(DEFAULTS)],
            capture_output=True, text=True, check=True,
        )
        self.assertEqual(json.loads(result.stdout)['effective']['ini']['post_max_size'], '96M')

    def test_image_fallback_ini_matches_defaults(self):
        data, _ = self.resolve()
        self.assertEqual(ini_directives(IMAGE_FALLBACK_INI.read_text()),
                         ini_directives(self.write_ini(data['effective'])))


class PrecedenceTests(PhpConfigTestCase):
    def test_override_beats_project_and_project_beats_defaults(self):
        data, _ = self.resolve(
            'php:\n  ini:\n    memory_limit: 256M\n    max_input_vars: 3000\n'
            '  fpm:\n    pm:\n      max_requests: 500\n',
            'php:\n  ini:\n    memory_limit: 512m\n  fpm:\n    avg_mem_per_child_mb: 96\n',
        )
        ini, fpm, origins = data['effective']['ini'], data['effective']['fpm'], data['origins']
        self.assertEqual((ini['memory_limit'], origins['ini.memory_limit']), ('512M', 'wp-runtime.override.yml'))
        self.assertEqual((ini['max_input_vars'], origins['ini.max_input_vars']), (3000, 'wp-runtime.yml'))
        self.assertEqual((ini['max_input_time'], origins['ini.max_input_time']), (60, 'defaults.yml'))
        self.assertEqual((fpm['pm']['max_requests'], origins['fpm.pm.max_requests']), (500, 'wp-runtime.yml'))
        self.assertEqual((fpm['avg_mem_per_child_mb'], origins['fpm.avg_mem_per_child_mb']),
                         (96, 'wp-runtime.override.yml'))

    def test_empty_values_fall_back_to_lower_layers(self):
        data, _ = self.resolve('php:\n  ini:\n    memory_limit: 256M\n',
                               'php:\n  ini:\n    memory_limit: null\n    max_input_vars: ""\n')
        self.assertEqual(data['effective']['ini']['memory_limit'], '256M')
        self.assertEqual(data['origins']['ini.memory_limit'], 'wp-runtime.yml')
        self.assertEqual(data['effective']['ini']['max_input_vars'], 2000)

    def test_additional_ini_directives_are_accepted(self):
        data, _ = self.resolve('php:\n  ini:\n    opcache.revalidate_freq: 0\n    date.timezone: America/Sao_Paulo\n'
                               '    display_errors: true\n')
        ini = data['effective']['ini']
        self.assertEqual(ini['opcache.revalidate_freq'], 0)
        self.assertEqual(ini['date.timezone'], 'America/Sao_Paulo')
        self.assertIs(ini['display_errors'], True)

    def test_errors_name_the_layer_that_defines_the_value(self):
        stderr = self.reject('php: {}\n', 'php:\n  ini:\n    memory_limit: lots\n')
        self.assertIn('wp-runtime.override.yml', stderr)
        self.assertIn('php.ini.memory_limit', stderr)


class TimeoutTests(PhpConfigTestCase):
    def timeouts(self, project):
        data, stderr = self.resolve(project)
        return (data['effective']['fpm']['request_terminate_timeout'], data['nginx']['fastcgi_read_timeout'],
                data['origins']['fpm.request_terminate_timeout']), stderr

    def test_automatic_timeout_follows_max_execution_time(self):
        self.assertEqual(self.timeouts('php:\n  ini:\n    max_execution_time: 300\n')[0], (305, '310s', 'auto'))

    def test_unlimited_execution_disables_the_automatic_timeout(self):
        self.assertEqual(self.timeouts('php:\n  ini:\n    max_execution_time: 0\n')[0], (0, '3600s', 'auto'))

    def test_explicit_timeout_replaces_the_automatic_value(self):
        values, stderr = self.timeouts('php:\n  fpm:\n    request_terminate_timeout: 600\n')
        self.assertEqual(values, (600, '605s', 'wp-runtime.yml'))
        self.assertEqual(stderr, '')

    def test_explicit_zero_disables_the_timeout(self):
        self.assertEqual(self.timeouts('php:\n  fpm:\n    request_terminate_timeout: 0\n')[0][:2], (0, '3600s'))

    def test_explicit_timeout_not_above_execution_time_warns(self):
        stderr = self.timeouts('php:\n  fpm:\n    request_terminate_timeout: 30\n')[1]
        self.assertIn('request_terminate_timeout', stderr)

    def test_invalid_timeout_is_rejected(self):
        self.assertIn('request_terminate_timeout', self.reject('php:\n  fpm:\n    request_terminate_timeout: -1\n'))


class UploadLimitTests(PhpConfigTestCase):
    def test_derived_post_max_size_accepts_uploads_at_the_limit(self):
        for upload in ('1M', '15M', '64M', '77M', '100M', '512M', '2G'):
            with self.subTest(upload=upload):
                data, _ = self.resolve(f'php:\n  ini:\n    upload_max_filesize: {upload}\n')
                post = data['effective']['ini']['post_max_size']
                self.assertGreaterEqual(to_bytes(post), upload_body_size(to_bytes(upload)))
                self.assertGreaterEqual(to_bytes(post), to_bytes(upload) + MIB)
                self.assertEqual(data['nginx']['client_max_body_size'], post)

    def test_default_post_max_size_is_kept_when_it_has_room(self):
        data, _ = self.resolve('php:\n  ini:\n    upload_max_filesize: 32M\n')
        self.assertEqual(data['effective']['ini']['post_max_size'], '96M')
        self.assertEqual(data['origins']['ini.post_max_size'], 'defaults.yml')

    def test_derived_post_max_size_is_reported_as_automatic(self):
        data, _ = self.resolve('php:\n  ini:\n    upload_max_filesize: 200M\n')
        self.assertEqual(data['effective']['ini']['post_max_size'], '250M')
        self.assertEqual(data['origins']['ini.post_max_size'], 'auto')

    def test_explicit_post_max_size_is_kept(self):
        data, stderr = self.resolve('php:\n  ini:\n    upload_max_filesize: 15M\n    post_max_size: 20M\n')
        self.assertEqual(data['effective']['ini']['post_max_size'], '20M')
        self.assertEqual(stderr, '')

    def test_explicit_post_max_size_without_margin_warns(self):
        _, stderr = self.resolve('php:\n  ini:\n    upload_max_filesize: 64M\n    post_max_size: 64M\n')
        self.assertIn('uploads close to the limit', stderr)

    def test_post_max_size_below_upload_is_rejected(self):
        stderr = self.reject('php:\n  ini:\n    upload_max_filesize: 64M\n    post_max_size: 32M\n')
        self.assertIn('post_max_size', stderr)

    def test_unlimited_post_max_size_disables_the_nginx_limit(self):
        data, _ = self.resolve('php:\n  ini:\n    post_max_size: 0\n')
        self.assertEqual(data['nginx']['client_max_body_size'], '0')


class RestrictedOptionTests(PhpConfigTestCase):
    def test_code_loading_ini_directives_are_rejected(self):
        for key in ('extension', 'zend_extension', 'extension_dir', 'auto_prepend_file', 'auto_append_file',
                    'opcache.preload', 'opcache.preload_user', 'OPcache.Preload', 'ffi.preload',
                    'sendmail_path', 'mail.log'):
            with self.subTest(key=key):
                stderr = self.reject(f'php:\n  ini:\n    {key}: /tmp/x.php\n')
                self.assertIn(f'php.ini.{key}', stderr)
                self.assertIn('not allowed', stderr)

    def test_code_loading_directives_are_rejected_in_the_override(self):
        self.assertIn('wp-runtime.override.yml',
                      self.reject('php: {}\n', 'php:\n  ini:\n    opcache.preload_user: www-data\n'))

    def test_unsafe_ini_values_are_rejected(self):
        for value in ('"a\\nb"', '"${HOME}"', '{revalidate_freq: 0}'):
            with self.subTest(value=value):
                self.reject(f'php:\n  ini:\n    opcache: {value}\n')

    def test_invalid_ini_names_are_rejected(self):
        self.assertIn('invalid directive name', self.reject('php:\n  ini:\n    "a b": 1\n'))

    def test_reserved_pm_options_are_rejected(self):
        for key in ('max_children', 'start_servers', 'min_spare_servers', 'max_spare_servers'):
            with self.subTest(key=key):
                stderr = self.reject(f'php:\n  fpm:\n    pm:\n      {key}: 10\n')
                self.assertIn(f'php.fpm.pm.{key}', stderr)
                self.assertIn('reserved', stderr)

    def test_pm_mode_is_reserved(self):
        self.assertIn('php.fpm.pm', self.reject('php:\n  fpm:\n    pm: ondemand\n'))

    def test_reserved_fpm_options_are_rejected(self):
        for key in ('listen', 'listen.mode', 'user', 'clear_env', 'php_admin_value'):
            with self.subTest(key=key):
                self.assertIn(f'php.fpm.{key}', self.reject(f'php:\n  fpm:\n    {key}: x\n'))

    def test_unsupported_fpm_options_are_rejected(self):
        self.assertIn('unsupported', self.reject('php:\n  fpm:\n    pm:\n      process_idle_timeout: 10s\n'))
        self.assertIn('unsupported', self.reject('php:\n  fpm:\n    slowlog_timeout: 5\n'))
        self.assertIn('php.fpm.pm.max_requests', self.reject('php:\n  fpm:\n    pm.max_requests: 10\n'))

    def test_directives_outside_php_ini_are_rejected(self):
        self.assertIn('php.ini.memory_limit', self.reject('php:\n  memory_limit: 256M\n'))
        self.assertIn('php.profile', self.reject('php:\n  profile: large\n'))


class IniRenderingTests(PhpConfigTestCase):
    def test_values_are_rendered_for_php(self):
        data, _ = self.resolve('php:\n  ini:\n    date.timezone: America/Sao_Paulo\n'
                               '    error_reporting: E_ALL & ~E_DEPRECATED\n    session.name: \'a"b\'\n')
        lines = self.write_ini(data['effective']).splitlines()
        for expected in ('memory_limit = 128M', 'post_max_size = 96M', 'max_execution_time = 90',
                         'display_errors = Off', 'date.timezone = "America/Sao_Paulo"',
                         'error_reporting = E_ALL & ~E_DEPRECATED', 'session.name = "a\\"b"'):
            self.assertIn(expected, lines)

    def test_constant_expressions_stay_unquoted(self):
        for expression in ('E_ALL', 'E_ALL & ~(E_DEPRECATED | E_STRICT)', '(E_ALL ^ E_NOTICE) & !E_WARNING',
                           'E_ALL & ~8192', '((E_ALL))'):
            with self.subTest(expression=expression):
                data, _ = self.resolve(f'php:\n  ini:\n    error_reporting: "{expression}"\n')
                self.assertIn(f'error_reporting = {expression}', self.write_ini(data['effective']).splitlines())

    def test_malformed_constant_expressions_are_rejected(self):
        for expression in ('E_ALL & ~(E_DEPRECATED', 'E_ALL) & (E_STRICT', 'E_ALL & ()', '(E_ALL &) E_NOTICE', 'E_ALL (E_NOTICE)', 'E_ALL & | E_NOTICE',
                           'E_ALL ! E_NOTICE', '(~)', 'E_ALL &'):
            with self.subTest(expression=expression):
                stderr = self.reject(f'php:\n  ini:\n    error_reporting: "{expression}"\n')
                self.assertIn('invalid constant expression', stderr)

    def test_other_strings_are_quoted(self):
        data, _ = self.resolve('php:\n  ini:\n    session.name: ABC DEF\n    date.timezone: UTC-3\n')
        lines = self.write_ini(data['effective']).splitlines()
        self.assertIn('session.name = "ABC DEF"', lines)
        self.assertIn('date.timezone = "UTC-3"', lines)

    def test_bare_words_that_php_reads_as_booleans_are_quoted(self):
        for word in ('NONE', 'OFF', 'NO', 'NULL', 'ON', 'TRUE', 'YES', 'FALSE', 'PHP_EOL'):
            with self.subTest(word=word):
                data, _ = self.resolve(f'php:\n  ini:\n    session.cookie_samesite: "{word}"\n')
                self.assertIn(f'session.cookie_samesite = "{word}"', self.write_ini(data['effective']).splitlines())


def run_lib(script, *args, check=True):
    return subprocess.run(['bash', '-c', f'source "$1" && shift && {script}', '_', str(PHP_LIB), *args],
                          capture_output=True, text=True, check=check)


class PhpStateTests(PhpConfigTestCase):
    def manifest(self, project):
        data, _ = self.resolve(project)
        manifest = self.dir / 'manifest.json'
        manifest.write_text(json.dumps({'php_effective': data['effective'], 'nginx': data['nginx']}))
        return manifest

    def write_ini_file(self, project):
        result = run_lib('write_wpr_php_ini_file "$@"', str(self.manifest(project)), str(self.dir / 'php'))
        return Path(result.stdout.strip())

    def test_each_ini_content_gets_its_own_file(self):
        first = self.write_ini_file('php:\n  ini:\n    memory_limit: 128M\n')
        self.assertRegex(first.name, r'^zz-wp-runtime\.\d+\.ini$')
        content = first.read_text()
        self.assertEqual(first, self.write_ini_file('php:\n  ini:\n    memory_limit: 128M\n'))
        second = self.write_ini_file('php:\n  ini:\n    memory_limit: 256M\n')
        self.assertNotEqual(first, second)
        self.assertEqual(first.read_text(), content)
        self.assertIn('memory_limit = 256M', second.read_text().splitlines())
        self.assertEqual(sorted(p.name for p in (self.dir / 'php').iterdir()), sorted([first.name, second.name]))

    def test_state_holds_the_ini_file_and_container_values(self):
        project = 'php:\n  ini:\n    max_execution_time: 300\n    post_max_size: 512M\n'
        ini = self.write_ini_file(project)
        state_file = self.dir / 'php/applied.json'
        run_lib('write_wpr_php_state "$@"', str(self.manifest(project)), str(ini), str(state_file))
        state = json.loads(state_file.read_text())
        self.assertEqual(state['version'], 1)
        self.assertEqual(state['ini_file'], ini.name)
        self.assertEqual(state['fpm']['request_terminate_timeout'], 305)
        self.assertEqual(state['fpm']['pm']['max_requests'], 1000)
        self.assertEqual(state['nginx'], {'client_max_body_size': '512M', 'fastcgi_read_timeout': '310s'})
        self.assertEqual(set(state), {'version', 'ini_file', 'fpm', 'nginx'})

    def test_only_states_in_the_current_format_are_used(self):
        state_file = self.dir / 'applied.json'
        for content, current in (('{"version": 1, "ini_file": "x.ini"}', True), ('{"version": 2}', False),
                                 ('{"ini_file": "x.ini"}', False), ('not json', False), (None, False)):
            with self.subTest(content=content):
                if content is None:
                    state_file.unlink(missing_ok=True)
                else:
                    state_file.write_text(content)
                result = run_lib('is_wpr_php_state_current "$@"', str(state_file), check=False)
                self.assertEqual(result.returncode == 0, current)

    def state_status(self, project):
        return run_lib('wpr_php_state_status "$@"', str(self.manifest(project)), str(self.dir / 'php')).stdout.strip()

    def apply(self, project):
        ini = self.write_ini_file(project)
        run_lib('write_wpr_php_state "$@"', str(self.manifest(project)), str(ini), str(self.dir / 'php/applied.json'))

    def test_state_status_compares_the_configuration_with_the_applied_state(self):
        project = 'php:\n  ini:\n    memory_limit: 256M\n'
        self.assertEqual(self.state_status(project), 'not_applied')
        self.apply(project)
        self.assertEqual(self.state_status(project), 'applied')
        state_file = self.dir / 'php/applied.json'
        state = json.loads(state_file.read_text())
        state['partial'] = True
        state_file.write_text(json.dumps(state))
        self.assertEqual(self.state_status(project), 'pending')
        self.apply(project)
        self.assertEqual(self.state_status('php:\n  ini:\n    memory_limit: 512M\n'), 'pending')
        self.assertEqual(self.state_status(project + '  fpm:\n    request_terminate_timeout: 600\n'), 'pending')
        (self.dir / 'php/applied.json').write_text('{"version": 0}')
        self.assertEqual(self.state_status(project), 'not_applied')

    def compose_apply(self, project, fail, *args, env=None):
        data, _ = self.resolve(project)
        root = str(self.dir)
        model = {
            'php_effective': data['effective'], 'nginx': data['nginx'],
            'paths': {key: root for key in ('php_dir', 'ssl_dir', 'wordpress_root_dir', 'npm_cache_dir',
                                           'yarn_cache_dir', 'composer_cache_dir', 'corepack_cache_dir',
                                           'mariadb_data_dir')},
            'webserver': {'hostname': 'localhost', 'port': 80, 'port_ssl': 443},
            'wordpress': {'debug': False, 'environment_type': 'local', 'db_user': 'user', 'db_password': 'pass',
                          'db_name': 'db', 'db_charset': 'utf8', 'table_prefix': 'wp_'},
            'mariadb': {'version': '10', 'port': 3306, 'root_password': 'pass'},
            'active_project': {'container_path': '/var/www/html/demo', 'host_path': root, 'kind': 'theme'},
            'mapped_projects': [],
        }
        model['paths']['php_dir'] = str(self.dir / 'php')
        model_file = self.dir / 'compose-model.json'
        model_file.write_text(json.dumps(model))
        script = r'''
            source "$1/lib/php.sh"
            _WPR_DIR=$1 _WPR_PROJECT_ROOT=$2 _WPR_PROJECT_NAME=${TEST_PROJECT:-test-project} _WPR_CONFIG_FILE=unused
            _WPR_DEFAULT_CONFIG_FILE=unused _WPR_IMAGE_NAME=test _WPR_VERSION=1 WPR_RUNTIME__IMAGE_TAG=test
            TEST_MODEL=$3 TEST_FAIL=$4
            shift 4
            requires_wpr_project() { :; }
            load_wpr_runtime_env() { :; }
            build_wpr_model_file() { cp "$TEST_MODEL" "$1"; }
            prepare_wpr_host_paths() { :; }
            build_wpr_services_payload_json() { echo '{}'; }
            get_docker_image_builder_version() { echo 1; }
            if [[ -n ${TEST_COMPOSE:-} ]]; then
                run_docker_compose() {
                    while [[ $# -gt 0 && $1 != up ]]; do shift; done
                    command docker compose -p "$_WPR_PROJECT_NAME" -f "$TEST_COMPOSE" "$@"
                }
            else
                run_docker_compose() { [[ $TEST_FAIL != 1 ]]; }
                docker() { [[ $1 == ps ]]; }
            fi
            source "$_WPR_DIR/commands/docker/compose.sh" "$@"
        '''
        return subprocess.run(['bash', '-c', script, '_', str(ROOT), root, str(model_file), str(int(fail)), *args],
                              capture_output=True, text=True, env=env)

    def test_failed_apply_marks_previous_state_pending_until_full_apply(self):
        project = 'php:\n  ini:\n    memory_limit: 256M\n'
        self.apply(project)
        state_file = self.dir / 'php/applied.json'
        previous = json.loads(state_file.read_text())
        changed_project = 'php:\n  ini:\n    memory_limit: 512M\n'
        result = self.compose_apply(changed_project, True, 'up', '-d', '--no-deps', 'wordpress')
        self.assertNotEqual(result.returncode, 0, result.stderr)
        state = json.loads(state_file.read_text())
        self.assertEqual(state, dict(previous, partial=True))
        self.assertEqual(self.state_status(project), 'pending')
        self.assertEqual(self.state_status(changed_project), 'pending')
        self.assertEqual(len(list((self.dir / 'php').glob('zz-wp-runtime.*.ini'))), 2)
        result = self.compose_apply(project, False, 'up', '-d')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.state_status(project), 'applied')

    def test_failed_first_apply_is_pending(self):
        project = 'php:\n  ini:\n    memory_limit: 256M\n'
        result = self.compose_apply(project, True, 'up', '-d', '--no-deps', 'wordpress')
        self.assertNotEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.state_status(project), 'pending')
        state = json.loads((self.dir / 'php/applied.json').read_text())
        self.assertTrue(state['partial'])
        self.assertTrue((self.dir / 'php' / state['ini_file']).is_file())

    @unittest.skipUnless(os.environ.get('WPR_TEST_DOCKER') == '1', 'set WPR_TEST_DOCKER=1 for Docker integration')
    def test_docker_recreation_failure_leaves_status_pending(self):
        project = 'php:\n  ini:\n    memory_limit: 256M\n'
        changed_project = 'php:\n  ini:\n    memory_limit: 512M\n'
        self.apply(project)
        previous = json.loads((self.dir / 'php/applied.json').read_text())
        old_ini = self.dir / 'php' / previous['ini_file']
        new_ini = self.write_ini_file(changed_project)
        valid_mount = self.dir / 'valid.txt'
        valid_mount.write_text('valid')
        compose = self.dir / 'integration-compose.yml'
        compose.write_text("""services:
  wordpress:
    image: php:8.2-cli
    command: sleep 300
    volumes:
      - type: bind
        source: ${TEST_INI}
        target: /tmp/test.ini
        bind:
          create_host_path: false
  nginx:
    image: php:8.2-cli
    command: sleep 300
    depends_on:
      - wordpress
    volumes:
      - type: bind
        source: ${TEST_MOUNT}
        target: /tmp/test.txt
        bind:
          create_host_path: false
""")
        project_name = 'wpr-failure-' + self.dir.name.lower()
        env = dict(os.environ, TEST_PROJECT=project_name, TEST_COMPOSE=str(compose),
                   TEST_INI=str(old_ini), TEST_MOUNT=str(valid_mount))
        base = ['docker', 'compose', '-p', project_name, '-f', str(compose)]
        self.addCleanup(subprocess.run, base + ['down', '--remove-orphans'], env=env,
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(base + ['up', '-d'], env=env, check=True, capture_output=True)
        old_id = subprocess.check_output(base + ['ps', '-aq', 'wordpress'], env=env, text=True).strip()
        env.update(TEST_INI=str(new_ini), TEST_MOUNT=str(self.dir / 'missing.txt'))
        result = self.compose_apply(changed_project, False, 'up', '-d', 'nginx', env=env)
        self.assertNotEqual(result.returncode, 0, result.stderr)
        self.assertIn('missing.txt', result.stderr)
        new_id = subprocess.check_output(base + ['ps', '-aq', 'wordpress'], env=env, text=True).strip()
        self.assertNotEqual(new_id, old_id, 'WordPress must have been recreated before the failure')
        self.assertEqual(json.loads((self.dir / 'php/applied.json').read_text()), dict(previous, partial=True))
        self.assertEqual(self.state_status(project), 'pending')
        self.assertEqual(self.state_status(changed_project), 'pending')
        env['TEST_MOUNT'] = str(valid_mount)
        result = self.compose_apply(changed_project, False, 'up', '-d', env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.state_status(changed_project), 'applied')

    def test_prune_keeps_mounted_and_current_ini_files(self):
        php_dir = self.dir / 'php'
        php_dir.mkdir()
        for name in ('zz-wp-runtime.ini', 'zz-wp-runtime.1.ini', 'zz-wp-runtime.2.ini', 'zz-wp-runtime.3.ini',
                     '.zz-wp-runtime.Ab12Cd', 'applied.json'):
            (php_dir / name).write_text('x')
        inspect = self.dir / 'inspect.json'
        inspect.write_text(json.dumps([{'Mounts': [{'Type': 'bind', 'Source': str(php_dir / 'zz-wp-runtime.2.ini')}]}]))
        script = ("mock_file=$1; shift; docker() { if [[ $1 == ps ]]; then [[ $2 == -aq && $3 == --filter && $4 == label=com.docker.compose.project=test-project ]] || return 1; echo container; "
                  "else cat \"$mock_file\"; fi; }; prune_wpr_php_ini_files \"$@\"")
        run_lib(script, str(inspect), str(php_dir), 'test-project', str(php_dir / 'zz-wp-runtime.3.ini'))
        self.assertEqual(sorted(p.name for p in php_dir.iterdir()),
                         ['.zz-wp-runtime.Ab12Cd', 'applied.json', 'zz-wp-runtime.2.ini', 'zz-wp-runtime.3.ini'])

    def test_prune_keeps_files_under_mounted_directory(self):
        php_dir = self.dir / 'php'
        php_dir.mkdir()
        ini = php_dir / 'zz-wp-runtime.1.ini'
        ini.write_text('x')
        inspect = self.dir / 'inspect.json'
        inspect.write_text(json.dumps([{'Mounts': [{'Type': 'bind', 'Source': str(self.dir)}]}]))
        script = ("mock_file=$1; shift; docker() { if [[ $1 == ps ]]; then [[ $2 == -aq && $3 == --filter && $4 == label=com.docker.compose.project=test-project ]] || return 1; echo container; "
                  "else cat \"$mock_file\"; fi; }; prune_wpr_php_ini_files \"$@\"")
        run_lib(script, str(inspect), str(php_dir), 'test-project')
        self.assertTrue(ini.exists())

    def test_prune_skips_cleanup_when_docker_inspection_fails(self):
        php_dir = self.dir / 'php'
        php_dir.mkdir()
        ini = php_dir / 'zz-wp-runtime.1.ini'
        ini.write_text('x')
        for script in ("docker() { return 1; }; prune_wpr_php_ini_files \"$@\"",
                       "docker() { if [[ $1 == ps ]]; then [[ $2 == -aq && $3 == --filter && $4 == label=com.docker.compose.project=test-project ]] || return 1; echo container; else return 1; fi; }; "
                       "prune_wpr_php_ini_files \"$@\"",
                       "docker() { if [[ $1 == ps ]]; then [[ $2 == -aq && $3 == --filter && $4 == label=com.docker.compose.project=test-project ]] || return 1; echo container; else echo invalid; fi; }; "
                       "prune_wpr_php_ini_files \"$@\""):
            with self.subTest(script=script):
                run_lib(script, str(php_dir), 'test-project')
                self.assertTrue(ini.exists())


class ComposeCommandTests(unittest.TestCase):
    def applies(self, *args):
        return run_lib('wpr_compose_applies_php_config "$@"', *args, check=False).returncode == 0

    def create_args(self, *args):
        return run_lib('wpr_compose_create_args "$@"', *args).stdout.splitlines()

    def test_commands_that_recreate_containers_apply_the_configuration(self):
        for args in (['up', '--no-build', '--force-recreate', '--remove-orphans'], ['create'], ['watch'],
                     ['--profile', 'dev', 'up'], ['-f', 'x.yml', 'up'], ['--ansi=never', 'up', '-d']):
            with self.subTest(args=args):
                self.assertTrue(self.applies(*args))

    def test_other_commands_keep_the_applied_configuration(self):
        for args in ([], ['down', '--remove-orphans'], ['stop'], ['ps'], ['config'], ['start'], ['restart'],
                     ['run', '--rm', 'wordpress', 'wp'], ['scale', 'wordpress=2'], ['up', '--no-recreate'],
                     ['--dry-run', 'up'], ['up', '--dry-run'], ['watch', '--no-up'], ['exec', 'wordpress', 'npm', 'run', 'up'],
                     ['logs', '-f', 'up'], ['--profile', 'up', 'ps'], ['-p']):
            with self.subTest(args=args):
                self.assertFalse(self.applies(*args))

    def test_create_arguments(self):
        self.assertEqual(self.create_args('up', '--no-build', '--force-recreate', '--remove-orphans'),
                         ['up', '--no-start', '--no-build', '--force-recreate', '--remove-orphans'])
        self.assertEqual(self.create_args('--profile', 'dev', '--ansi=never', 'up', '-d', '--wait', 'nginx'),
                         ['--profile', 'dev', '--ansi=never', 'up', '--no-start', 'nginx'])
        self.assertEqual(self.create_args('watch'), ['up', '--no-start'])
        self.assertEqual(self.create_args('up', '-d', '--no-deps', 'wordpress'),
                         ['up', '--no-start', '--no-deps', 'wordpress'])
        self.assertEqual(self.create_args('up', '--wait-timeout', '30', '--scale', 'wordpress=2', 'wordpress'),
                         ['up', '--no-start', '--scale', 'wordpress=2', 'wordpress'])


@unittest.skipUnless(os.environ.get('WPR_TEST_DOCKER') == '1', 'set WPR_TEST_DOCKER=1 for Docker integration')
class ComposeContainerTests(ComposeCommandTests):
    def test_prune_retains_ini_of_stopped_container(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            old = root / 'zz-wp-runtime.1.ini'
            current = root / 'zz-wp-runtime.2.ini'
            unused = root / 'zz-wp-runtime.3.ini'
            for ini in (old, current, unused):
                ini.write_text('precision = 7\n')
            container = subprocess.check_output(['docker', 'create', '--label', 'com.docker.compose.project=test-project', '--mount',
                                                 f'type=bind,src={old},dst=/tmp/test.ini,readonly',
                                                 'php:8.2-cli'], text=True).strip()
            self.addCleanup(subprocess.run, ['docker', 'rm', '-f', container],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            run_lib('prune_wpr_php_ini_files "$@"', str(root), 'test-project', str(current))
            self.assertTrue(old.exists())
            self.assertTrue(current.exists())
            self.assertFalse(unused.exists())
            subprocess.run(['docker', 'rm', container], check=True, capture_output=True)
            run_lib('prune_wpr_php_ini_files "$@"', str(root), 'test-project', str(current))
            self.assertFalse(old.exists())

    def test_selected_service_does_not_stop_other_containers(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            compose = root / 'compose.yaml'
            compose.write_text("""services:
  wordpress:
    image: php:8.2-cli
    command: sleep 300
    environment:
      PHP_SETTING: ${PHP_SETTING}
  nginx:
    image: php:8.2-cli
    command: sleep 300
    environment:
      PHP_SETTING: ${PHP_SETTING}
  mariadb:
    image: php:8.2-cli
    command: sleep 300
""")
            base = ['docker', 'compose', '-p', 'wpr-test-' + root.name.lower(), '-f', str(compose)]
            env = dict(os.environ, PHP_SETTING='old')
            self.addCleanup(subprocess.run, base + ['down', '--remove-orphans'], env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(base + ['up', '-d'], env=env, check=True, capture_output=True)
            nginx = subprocess.check_output(base + ['ps', '-q', 'nginx'], env=env, text=True).strip()
            env['PHP_SETTING'] = 'new'
            subprocess.run(base + self.create_args('up', '-d', '--no-deps', 'wordpress'),
                           env=env, check=True, capture_output=True)
            subprocess.run(base + ['up', '-d', '--no-deps', 'wordpress'], env=env, check=True, capture_output=True)
            self.assertEqual(subprocess.check_output(base + ['ps', '-q', 'nginx'], env=env, text=True).strip(), nginx)
            self.assertEqual(subprocess.check_output(['docker', 'inspect', '-f', '{{.State.Running}}', nginx],
                                                     text=True).strip(), 'true')


class FpmGeneratorTests(unittest.TestCase):
    def generate(self, **env):
        with tempfile.TemporaryDirectory() as d:
            pool = Path(d) / 'www.conf'
            base = {k: v for k, v in os.environ.items()
                    if not k.startswith(('PHP_', 'AVG_MEM', 'MEM_OVERHEAD', 'WORKERS_PER'))}
            subprocess.run(['sh', str(FPM_GENERATOR)], env=dict(base, PHP_FPM_POOL_CONF=str(pool), **env),
                           capture_output=True, text=True, check=True)
            return dict(re.findall(r'^(\S+) = (.*)$', pool.read_text(), re.M))

    def test_fallback_matches_defaults(self):
        pool = self.generate()
        self.assertEqual((pool['request_terminate_timeout'], pool['pm.max_requests']), ('95', '1000'))

    def test_timeout_resolved_by_wpr_is_used(self):
        self.assertEqual(self.generate(PHP_REQUEST_TERMINATE_TIMEOUT='600')['request_terminate_timeout'], '600')
        self.assertEqual(self.generate(PHP_REQUEST_TERMINATE_TIMEOUT='0')['request_terminate_timeout'], '0')

    def test_timeout_derived_from_execution_time(self):
        self.assertEqual(self.generate(PHP_MAX_EXECUTION_TIME='0')['request_terminate_timeout'], '0')
        self.assertEqual(self.generate(PHP_MAX_EXECUTION_TIME='120')['request_terminate_timeout'], '125')


if __name__ == '__main__':
    unittest.main()
