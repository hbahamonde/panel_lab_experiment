# Lab materials

Printed and projected materials for the UTU Choice Lab sessions (room LS31,
Rehtorinpellonkatu 3, 3rd floor). Everything participants see is in Finnish.
The researcher protocol is in English, with the Finnish sentences you need to say.

| Folder | What | Print |
| --- | --- | --- |
| `01_protocol/` | `lab_protocol.pdf`: checklist from the days before to close-down, a Finnish phrasebook, and the session log (last page) | One copy per session |
| `02_seat_numbers/` | `istumapaikat.pdf`: page 1 has seat slips 1–25 (front), page 2 the back with boxes for the payment code, pages 3–4 the VARA (reserve) slips. `poytanumerot.pdf`: optional fold-in-half desk cards | Pages 1–2 duplex on thick paper, a fresh set every session; VARA slips once |
| `03_signs/` | `kyltit.pdf`: 3rd floor with arrows (right, left, straight on), door, silence, wait here, study has started, payment desk, wait your turn | Once; laminate |
| `04_projector/` | `tervetuloa.html`: narrated welcome with Finnish speech. `tervetuloa_slides.pdf`: the same slides without sound | — |
| `05_invitation/` | `kutsu.txt` to paste into TOKA; `kutsu.pdf` for the record | — |
| `06_end_session/` | Code behind `end_session.command` in the repository root | — |
| `shared/` | Logo and the facts used everywhere (`utu_lab.tex`) | — |

After you change a fact in `shared/utu_lab.tex` (fee, room, study name),
double-click `build_all.command` to rebuild every PDF.

## Projector welcome

Copy the whole `04_projector/` folder to the supervisor PC and open `tervetuloa.html`
in Chrome or Edge (on a Mac: right-click the file → Open With → Google Chrome).

- Click the page once or press `Space`: the welcome starts with sound and moves on by itself. Browsers never play sound before that first click. Eight slides play in about 2 minutes, each read aloud in Finnish.
- If the sound is blocked, a red note in English appears at the top; click again or press `Space` to replay the slide with sound. No note but still silent: check the computer's volume and speaker output.
- `O` shows the silent "wait in your seat" slide while people finish.
- `L` plays "thank you, you may now stand up and go to the payment desk".
- `F` toggles full screen and `?` lists the keys.

The voice is macOS's Finnish "Satu". To change what it says, edit `narration_fi.txt`
and double-click `build_welcome.command` (on a Mac). For a more natural voice, first
download "Satu (Premium)" under System Settings → Accessibility → Spoken Content →
System voice → Manage Voices; the build picks it up automatically. Listen once on
the room speakers: the word "MobilePay" is respelled for the voice in
`build_welcome.py` (`PRONUNCIATION`), and you can adjust it there.

## End of session

Once every participant is on the final page, double-click `end_session.command` in
the repository root. It already knows the server (`tutkimus1.otree.choicelab.utu.fi`)
and the data archive. The first run asks once for the oTree admin password and keeps
it in `~/.config/panel_lab_experiment/server.json`, outside the repository and
readable only by you. No REST key is needed. It then:

1. logs in and takes the newest session of the study (it asks first if that session did not start today);
2. saves that session's export, read-only and with SHA-256 checksums, to `data/<date>_<session>/`;
3. saves the payment list (payment code and euros only) to `payments/<date>_<session>_payments.csv`, prints it sorted by code with a total, and opens it. It warns if someone is not on the final page yet (wait, then double-click again) or if an amount falls outside EUR 10–15;
4. versions the data: `data/` is its own git repository, separate from this public one. Each session becomes one commit, pushed to the UTU archive. A rerun after a late finisher adds a new version; an unchanged rerun adds nothing.

Two Terminal options: `./end_session.command --choose` lists recent sessions to pick an older one, and `./end_session.command --setup` changes the server, admin user name, password or archive.

### Where the data archive lives

The archive is the private project `hibano/panel_lab_data` on [gitlab.utu.fi](https://gitlab.utu.fi) (UTU single sign-on), reached over SSH. The GitLab page doesn't say where the server is hosted, so confirm with UTU IT that it counts as UTU storage for personal data. The alternative is a bare repository on a UTU network drive: `git init --bare /Volumes/<drive>/panel_lab_data.git`, then give that path to `--setup`. Avoid sync folders (OneDrive, Seafile client): syncing can corrupt git repositories.

For analysis, clone the archive into `data/` on your encrypted UTU laptop (`git clone git@gitlab.utu.fi:hibano/panel_lab_data.git data`) and double-click `build_paper.command`. Never edit the raw exports.

### What the script never does

- **Push to GitHub, GitLab.com or Bitbucket.** It refuses those addresses, even private ones. The consent screen tells participants their data are stored on University of Turku servers in Finland, and the data management plan (Attachment 10) rules out transfers outside the EU. A private GitHub repo deleted later would still be a transfer that happened. If you want GitHub anyway, get the DPO's approval and amend the consent and plan first; the blocked hosts are listed in `BLOCKED_GIT_HOSTS` in `end_session.py`.
- **Version `payments/`.** The plan requires deleting the payment list after reconciliation, and git history cannot forget.
- **Touch this public repository.** `data/` and `payments/` are git-ignored here.

## Logo

`shared/utu_logo.pdf` is the English "University of Turku" logo from the ethics
documents. To use the Finnish "Turun yliopisto" logo, download it from the UTU
brand bank, save it as `shared/utu_logo.pdf`, and run `build_all.command`.
