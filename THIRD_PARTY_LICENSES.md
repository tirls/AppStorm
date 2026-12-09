# Third-Party Licenses

App Storm builds upon and bundles the following open-source projects in its source tree and prebuilt IPA releases.

---

## Asspp & ApplePackage

- **Upstream**: https://github.com/Lakr233/Asspp · https://github.com/Lakr233/ApplePackage
- **License**: MIT License
- **Copyright**: Copyright (c) 2025 Lakr Aream

```text
MIT License

Copyright (c) 2025 Lakr Aream

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## ipatool

- **Upstream**: https://github.com/majd/ipatool
- **License**: MIT License
- **Copyright**: Copyright (c) 2021 Majd Alfhaily
- **Integration**: Built into the iOS app as a Go static library (`IPAToolBridge/`) via `Resources/Scripts/build.ipatool.sh` (see the script for the exact pinned revision).

```text
MIT License

Copyright (c) 2021 Majd Alfhaily

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## Unicorn Engine (TCI Interpreter)

- **Upstream**: https://github.com/unicorn-engine/unicorn
- **Fork used**: https://github.com/Naville/unicorn
- **License**: GNU General Public License v2.0 (GPL-2.0) — https://www.gnu.org/licenses/old-licenses/gpl-2.0.html
- **Integration**: Statically linked into the iOS release IPA (`libunicorn.a`) for AArch64 emulation via `Resources/Scripts/build.ipatool.sh`. The exact commit revision, archive SHA-256 checksum, and complete build instructions are published in `Resources/Scripts/build.ipatool.sh`.
