"""The one version number, for the server and every app (v2.14 Item 7).

Change it here, then run `python packaging/set_version.py` to copy it into the files that carry
their own (the package, the installer, both Electron apps, the tablet app and the Chrome
extension). A test fails if any of them has drifted. The tablet's `+N` build counter is its own.
"""

__version__ = "1.1.0"

# "beta" or "final": which kind of release this build is. Version numbers must be plain X.Y.Z (the Windows
# installer needs it), so this is how a server knows whether to be told about betas (v2.14 Item 12). Set it to
# "final" for the first final release.
CHANNEL = "beta"
