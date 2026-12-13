"""Check that progress reports cannot change bytes or HTTP framing."""
import contextlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import bridge_core as bridge
import progress


class ProgressTests(unittest.TestCase):
    def setUp(self):
        self.stream = io.StringIO()
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        stack.enter_context(contextlib.redirect_stdout(self.stream))
        stack.enter_context(patch.object(progress, 'enabled', True))
        progress.begin('page.pdf', 2, 3)

    def test_native_http_framing(self):
        body = bytes(range(256)) * 2000
        connection = bridge.Connection('192.168.12.34')
        connection.sock = 'test'
        with patch.object(connection, 'check'), patch.object(bridge, 'NativeHTTP') as http:
            client = http.return_value
            client.getresponse.return_value.status = 201
            self.assertEqual(connection.call('POST', '/upload', body, 'multipart/form-data')[0], 201)
            kwargs = client.request.call_args.kwargs
            self.assertEqual(kwargs['headers']['Content-Length'], str(len(body)))
            self.assertEqual(b''.join(kwargs['body']), body)
        events = list(map(json.loads, self.stream.getvalue().splitlines()))
        self.assertEqual(events[-1], dict(stage='upload', done=len(body), total=len(body),
                                          index=2, count=3, name='page.pdf'))

    def test_unknown_total_and_ssh_input(self):
        progress.report('download', 123, None)
        event = json.loads(self.stream.getvalue().splitlines()[-1])
        self.assertEqual((event['done'],event['total']),(123,0))
        with tempfile.TemporaryFile() as src:
            src.write(b'example')
            src.seek(0)
            with progress.ssh_input(src, 7):
                self.assertEqual(src.read(), b'example')
            self.assertEqual(src.tell(), 7)
