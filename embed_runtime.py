#!/usr/bin/env python3
"""Copy patch_runtime.lua into index.html, so the page works as one standalone file.

Run this after editing patch_runtime.lua. tests/run.sh fails if the two differ.
"""
import re
from pathlib import Path

here = Path(__file__).resolve().parent
page = (here / 'index.html').read_text(encoding='utf-8')
lua = (here / 'patch_runtime.lua').read_text(encoding='utf-8')
if re.search(r'</script|<!--', lua, re.I):
    raise SystemExit('patch_runtime.lua contains text that would break the HTML embed')
open_tag = '<script type="text/plain" id="patch-runtime">'
new, n = re.subn(re.escape(open_tag) + r'.*?</script>', lambda _: open_tag + lua + '</script>', page, count=1, flags=re.S)
if n != 1:
    raise SystemExit('embed tag not found in index.html')
(here / 'index.html').write_text(new, encoding='utf-8')
