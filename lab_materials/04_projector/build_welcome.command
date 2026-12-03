#!/bin/zsh
# Double-click to rebuild the projector slides, slide images and Finnish narration.
cd "${0:A:h}" || exit 1
/usr/bin/env python3 build_welcome.py
status=$?
echo
read "?Press Return to close this window."
exit $status
