# WinGet signed-installer policy

The operator explicitly approved this optional policy on 8 December 2026.
Version 2.0 implements it, **disabled in a fresh delivery**.

Enable it under **Connection → Installer verification → Save verification policy**,
using the Windows account that runs updates. Imports cannot activate this local setting.

For WinGet profiles without signer pins, packaging requires:

1. An independently retrieved manifest from `microsoft/winget-pkgs`.
2. Its SHA-256 and the profile's approved download domains.
3. A valid Windows Authenticode signature and certificate chain.
4. The configured installer family; family/domain changes stop for review.
5. The primary WinGet source. Alternate providers and local/SMB feeds still require exact signers.

**Existing exact signer pins always apply**, even with this policy enabled.
No endpoint protection or Windows signature verification is disabled.

This optional rule accepts a valid signer not approved individually. A valid
signature is not organizational approval. Exact signer pins remain available.

Catalogue completeness describes configuration. Unsigned installers stop during
actual packaging. Approval does not authorize downloading installers during
development, installing on this device or publishing to Intune.
