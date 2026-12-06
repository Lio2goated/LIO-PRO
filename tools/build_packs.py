"""
RETIRED - the old Lio Tweaks package builder (retired 2026-12-06).

This file is a stub. It writes nothing and always exits with code 2.
The old builder generated Lio-named packages and installers and rewrote netlify/lib/downloads-data.mjs,
which would make downloads live. It is kept, not runnable, in
archive/RETIRED-old-Lio-builder-DO-NOT-RUN-2026-12-06/ (see README.txt there).

To build the packages now:  python3 tools/build_void_packs.py
(It builds the four Void Gaming Tweaks zips into packs-src/dist and never touches downloads-data.mjs.)
"""
import sys

MESSAGE = (
    "tools/build_packs.py is RETIRED and did nothing.\n"
    "It used to build the old Lio Tweaks packages and make them downloadable.\n"
    "To build the Void Gaming Tweaks packages, run:  python3 tools/build_void_packs.py\n"
    "Downloads stay paused until real Windows 10 and 11 testing passes and they are approved.\n"
    "Details: archive/RETIRED-old-Lio-builder-DO-NOT-RUN-2026-12-06/README.txt"
)

if __name__ == "__main__":
    print(MESSAGE, file=sys.stderr)
    sys.exit(2)
