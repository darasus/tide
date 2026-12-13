# Third-party notices

Run `python3 scripts/notices.py > Third-Party-Notices.txt` from the repository root.
The bundle script includes this document, Tide's MIT license, the privacy notice and
`share/doc/rust/COPYRIGHT-library.html` from the Rust compiler distribution.
The notices include both macOS targets and the unmodified option-ext source.

After changing a dependency, run `python3 scripts/notices.py --inventory` and compare
the output with [inventory.txt](inventory.txt). Review new versions, upstream
copyrights, nested dependencies, notices and source obligations before updating the
inventory. The packaging check detects graph changes. It cannot evaluate legal terms.

## Files missing from published packages

- [assert_cfg](https://github.com/rodrimati1992/assert_cfg/blob/4799cdc4e5e1a94ef6bdb24d8c5e7a71c72e2601/LICENSE-ZLIB.md)
- [commoncrypto and commoncrypto-sys](https://github.com/malept/rust-commoncrypto/blob/master/LICENSE)
- [governor](https://github.com/boinkor-net/governor/blob/9f3a79dd47dd32acd589c562b8d4fefe99b93372/LICENSE)
- [objc2 MIT notice](https://github.com/madsmtm/objc2/blob/5237cbf081d04ef75a1f6a207b4018e7c1ae7438/LICENSE.txt) and [project licensing notes](https://github.com/madsmtm/objc2/blob/d7d2fa23ceaa5e6096c923b081040e5d81b3b9df/LICENSE.md)
- [rqbit](https://github.com/ikatson/rqbit/blob/4309d38769ef93f6ee4f01a1ab147009a197fa8f/LICENSE)
- [seahash](https://gitlab.redox-os.org/redox-os/seahash/-/raw/master/LICENSE)
- [taffy](https://github.com/DioxusLabs/taffy/blob/d0ab9cf7344d702d2d24774d31e5237bde989c14/LICENSE)

For packages offering Apache-2.0 without a bundled text, the generator includes
the complete Apache-2.0 terms from the locked anyhow package.
