#!/bin/zsh
# Double-click at the end of a lab session, once everyone is on the final page.
# One click: logs in to https://tutkimus1.otree.choicelab.utu.fi, takes today's newest
# study session, saves its data to data/ and its payment list to payments/, and pushes
# the data to the UTU archive (gitlab.utu.fi). Never to GitHub. payments/ is never versioned.
# The first run asks once for the oTree admin password. From Terminal: --choose (pick
# another session), --setup (change the saved settings). Code: lab_materials/06_end_session/.

SCRIPT_DIR="${0:A:h}"
cd "$SCRIPT_DIR" || exit 1
clear
/usr/bin/env python3 "$SCRIPT_DIR/lab_materials/06_end_session/end_session.py" "$@"
status=$?
echo
read "?Press Return to close this window."
exit $status
