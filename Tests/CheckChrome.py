"""Isolated Chromium, local-only fixture, real native messaging + Swift client.

Run with python3 Tests/CheckChrome.py from the checkout on macOS after
installing Playwright and its Chromium runtime. No user browser profile.
"""
from pathlib import Path
import json
import shutil
import subprocess
import tempfile
import time

from playwright.sync_api import sync_playwright

HTML = """<!doctype html>
<article><h2>Atlas</h2><a href="/a">Open PDF</a></article>
<article><h2>Nova</h2><a href="/b">Open PDF</a></article>
<button hidden>Hidden</button>
<div id="rich" contenteditable="true" role="textbox" style="min-height:44px"></div>
<textarea id="multi"></textarea>
<button aria-pressed="false">Toggle</button>
<input readonly type="text" placeholder="Immutable">
<form><button type="reset">Reset</button></form>
<input placeholder="Search" value="NeverExport" type="text">
<button disabled>disabled</button>"""


def prepare(root):
    ext = root / 'chrome'
    shutil.copytree('Chrome', ext)
    manifest = json.loads((ext / 'manifest.json').read_text())
    assert not manifest.get('host_permissions')
    manifest['host_permissions'] = ['http://127.0.0.1/*']
    (ext / 'manifest.json').write_text(json.dumps(manifest))
    host_dir = root / 'browser' / 'NativeMessagingHosts'
    host_dir.mkdir(parents=True)
    ident = (ext / 'extension-id.txt').read_text().strip()
    host = dict(name='dev.flashdive.structure', description='Test', type='stdio',
                path=str(root / 'FlashDiveChrome'),
                allowed_origins=['chrome-extension://' + ident + '/'])
    (host_dir / 'dev.flashdive.structure.json').write_text(json.dumps(host))
    # Separate the Unix socket from a running desktop installation.
    frames = root / 'NativeFrames.swift'
    frames.write_text(Path('Sources/NativeFrames.swift').read_text().replace(
        'FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlashDive/Bridge")',
        'Bundle.main.executableURL!.deletingLastPathComponent()'))
    main = root / 'main.swift'
    main.write_text('import Foundation\nguard let data=NativeFrames.request() else{exit(1)}\nFileHandle.standardOutput.write(data)')
    for source, exe in [(main, 'FlashDive'), ('Tools/ChromeHost/main.swift', 'FlashDiveChrome')]:
        subprocess.run(['./compiler.sh', frames, source, '-o', root / exe], check=True)
    return ext


def run(root):
    ext = prepare(root)
    with sync_playwright() as p:
        ctx = p.chromium.launch_persistent_context(
            str(root / 'browser'), channel='chromium', headless=True,
            args=[f'--disable-extensions-except={ext}', f'--load-extension={ext}'])
        try:
            ctx.route('**/*', lambda route: route.fulfill(body=HTML, content_type='text/html'))
            page = ctx.pages[0]
            page.goto('http://127.0.0.1:4242/')
            page.bring_to_front()
            worker = ctx.service_workers[0] if ctx.service_workers else ctx.wait_for_event('serviceworker', timeout=5000)
            for _ in range(100):
                if (root / 'chrome.sock').exists():
                    break
                page.wait_for_timeout(50)
            assert (root / "chrome.sock").exists(), worker.evaluate("!!port")
            assert worker.evaluate('!!port')
            def read():
                return json.loads(subprocess.check_output([root / 'FlashDive'], timeout=2))['page']
            result = read()
            assert result and 'NeverExport' not in str(result) and len(result['rows']) == 3
            assert [r['group'] for r in result['rows'][:2]] == ['Atlas', 'Nova']
            for _ in range(3):
                start = time.monotonic()
                assert read() == result
                print('DOM + IPC + client launch ms', round(1000*(time.monotonic()-start), 2))
            page.locator('input[placeholder=Search]').focus()
            assert len(read()['rows']) == 2 and not read()['focus']['empty']
            for selector in ('#rich', '#multi'):
                target = page.locator(selector)
                target.click()
                first = read()['focus']
                assert first['empty'] and first['box'][2] > 0
                target.fill('PrivateDraft')
                snap = read()
                assert snap['focus']['node'] == first['node'] and not snap['focus']['empty']
                assert 'PrivateDraft' not in str(snap)
            page.evaluate("""() => {
                document.querySelector('#multi').placeholder='Notes';
                document.querySelector('#rich').setAttribute('aria-label','Rich editor');
                document.body.insertAdjacentHTML('beforeend',
                  '<input id="search" type="search" placeholder="Query" value="SecretSearch">'+
                  '<input id="plain" placeholder="Text label" value="HiddenDraft">'+
                  '<textarea readonly placeholder="NoEdits"></textarea>'+
                  '<div aria-label="NoEdit" contenteditable="false">NoEdit</div>'+
                  '<div contenteditable="true" aria-disabled="true" aria-label="NoInput">NoInput</div>');
            }""")
            page.locator('#search').focus()
            result=read()
            assert result['focus']['search'] and not result['focus']['empty']
            assert 'SecretSearch' not in str(result) and 'HiddenDraft' not in str(result) and 'PrivateDraft' not in str(result)
            labels={r['name']:r['role'] for r in result['rows']}
            assert labels.get('Rich editor') == labels.get('Notes') == 'AXTextArea'
            assert labels.get('Text label') == 'AXTextField'
            empty={r['name']:r.get('emptyEditor') for r in result['rows']}
            assert empty['Notes'] is empty['Rich editor'] is empty['Text label'] is False
            page.locator('#rich').fill('')
            page.locator('#search').focus()
            assert next(r for r in read()['rows'] if r["name"]=="Rich editor")["emptyEditor"] is True
            assert not {'NoEdits','NoEdit','NoInput','Query'}.intersection(labels)
            page.locator('input[readonly]').focus()
            assert not read().get('focus')
            page.evaluate("document.body.insertAdjacentHTML('beforeend','<input type=password>')")
            assert read() is None
            page.goto('http://localhost:4242/')
            assert read() is None
            print('CHROME PASS · site scope, duplicate labels, no input values, password exclusion, peer IPC')
        finally:
            ctx.close()


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(dir='/tmp') as tmp:
        run(Path(tmp).resolve())
