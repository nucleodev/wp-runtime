#!/usr/bin/env python3
"""Exercise the local SSL certificate generation (ensure_wpr_local_ssl) with OpenSSL."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = '''
source "$1/lib/helpers.sh"; source "$1/lib/project.sh"
command() { [[ "$2" != mkcert ]] && builtin command "$@"; }
ensure_wpr_local_ssl "$2" "$3"
'''


@unittest.skipUnless(shutil.which('openssl'), 'openssl is required')
class LocalSslTests(unittest.TestCase):
    def certificate_names(self, hostname):
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(['bash', '-c', SCRIPT, '_', str(ROOT), tmp, hostname], check=True)
            output = subprocess.check_output(['openssl', 'x509', '-in', f'{tmp}/self-signed.crt', '-noout', '-ext',
                                              'subjectAltName'], text=True)
        return [name.strip() for name in output.splitlines()[1].split(',')]

    def test_covers_the_hostname_and_its_subdomains(self):
        self.assertEqual(self.certificate_names('demo.localhost'),
                         ['DNS:demo.localhost', 'DNS:*.demo.localhost', 'DNS:localhost', 'IP Address:127.0.0.1'])

    def test_ip_address_uses_an_ip_entry_without_wildcard(self):
        self.assertEqual(self.certificate_names('192.168.0.10'),
                         ['IP Address:192.168.0.10', 'DNS:localhost', 'IP Address:127.0.0.1'])


if __name__ == '__main__':
    unittest.main()
