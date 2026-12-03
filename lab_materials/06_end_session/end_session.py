#!/usr/bin/env python3
"""End of a lab session: one click downloads the data and the payment list.

Run it by double-clicking end_session.command in the repository root, once every
participant is on the final page.

What it does
  1. Logs in to the study's oTree server and finds the newest study session.
  2. Saves that session's data, read-only and with checksums:
       data/<date>_<session>/all_apps_wide_<session>.csv   (every app, every round)
       data/<date>_<session>/session.json                  (what, when, how many)
       data/<date>_<session>/SHA256SUMS.txt
  3. Saves the payment list (payment code + euros, nothing else), prints it sorted
     by code with a total, checks it and opens it:
       payments/<date>_<session>_payments.csv
  4. Versions the research data: data/ is its own git repository, separate from this
     public code repository. Each session becomes one commit, pushed to the UTU
     archive (gitlab.utu.fi). A re-download after a late finisher is a new version.

What it never does: put data or payments in this code repository, or push them to
github.com, gitlab.com or bitbucket.org. Participants were told their data stay on
University of Turku servers in Finland, and this code repository is public.
payments/ is never versioned: the payment list is deleted after reconciliation.

The first run asks once for the oTree admin password (or uses OTREE_REST_KEY if the
server has one) and stores it in ~/.config/panel_lab_experiment/server.json, outside
the repository and readable only by you. Python standard library only.

Options: --choose  pick another session    --setup  change the saved settings
         --no-open don't open the CSV       --init-archive  create data/ and push it
"""

import argparse
import csv
import datetime as dt
import getpass
import hashlib
import http.cookiejar
import io
import json
import os
import re
import stat
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DATA_DIR = REPO / 'data'
PAYMENTS_DIR = REPO / 'payments'
CONFIG_FILE = Path.home() / '.config' / 'panel_lab_experiment' / 'server.json'

DEFAULT_SERVER = 'https://tutkimus1.otree.choicelab.utu.fi'
STUDY_CONFIG = 'panel_lab_experiment'
MIN_EUR, MAX_EUR = Decimal('10.00'), Decimal('15.00')
ARCHIVE_REMOTE = 'archive'
# Hosts outside UTU. Participants were told their data stay on UTU servers in Finland.
# Remove a host here only after the UTU Data Protection Officer approves it and the
# consent text and data management plan are amended.
BLOCKED_GIT_HOSTS = ('github.com', 'gitlab.com', 'bitbucket.org')
TRUE = ('1', 'True', 'true')


# ----------------------------------------------------------------------------- helpers

def say(message=''):
    print(message, flush=True)


def stop(message):
    say()
    say(f'STOPPED: {message}')
    sys.exit(1)


def saved_config():
    return json.loads(CONFIG_FILE.read_text()) if CONFIG_FILE.exists() else {}


def save_config(config):
    CONFIG_FILE.parent.mkdir(parents=True, exist_ok=True)
    CONFIG_FILE.write_text(json.dumps(config, indent=2))
    CONFIG_FILE.chmod(stat.S_IRUSR | stat.S_IWUSR)


def ask(prompt, current):
    shown = f' [{current}]' if current else ''
    return input(f'{prompt}{shown}: ').strip() or current


def load_config(force_setup):
    saved = {k: v for k, v in saved_config().items() if v}  # ignore empty saved values
    config = {'server_url': DEFAULT_SERVER, 'admin_username': 'admin', **saved}
    # Environment variables win for one-off runs; they are never saved.
    for key, env in (('server_url', 'OTREE_SERVER_URL'), ('rest_key', 'OTREE_REST_KEY'),
                     ('admin_password', 'OTREE_ADMIN_PASSWORD')):
        if os.environ.get(env):
            config[key] = os.environ[env]
    if not force_setup and (config.get('rest_key') or config.get('admin_password')):
        return config

    say('One-time setup (saved outside the repository). Return keeps the value in [brackets].')
    if force_setup:
        url = ask('oTree server address', config['server_url']).rstrip('/')
        config['server_url'] = url if url.startswith(('http://', 'https://')) else 'https://' + url
        config['admin_username'] = ask('oTree admin username', config['admin_username'])
        config['archive_remote'] = ask('Data archive (git remote on UTU storage)',
                                       config.get('archive_remote', ''))
    password = getpass.getpass(f'oTree admin password for {config["server_url"]} '
                               '(typing is hidden): ').strip()
    if password:
        config['admin_password'] = password
    if not (config.get('admin_password') or config.get('rest_key')):
        stop('The admin password is needed to download the data.')
    save_config({k: v for k, v in config.items() if v})
    say(f'Saved to {CONFIG_FILE}')
    return config


class Server:
    """Talks to oTree: REST key if the server has one, otherwise the admin login."""

    def __init__(self, config):
        self.url = config['server_url'].rstrip('/')
        self.rest_key = config.get('rest_key', '')
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
        if not self.rest_key:
            self.login(config.get('admin_username', 'admin'), config['admin_password'])

    def open(self, path, data=None, headers=None):
        request = urllib.request.Request(self.url + path, data=data, headers=headers or {})
        try:
            with self.opener.open(request, timeout=120) as response:
                return response.geturl(), response.read().decode('utf-8-sig')
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode('utf-8', 'replace')[:300].strip()
            if exc.code == 403 and self.rest_key:
                stop(f'The server refused the REST key ({detail}). Run with --setup.')
            stop(f'{self.url}{path} answered HTTP {exc.code}: {detail}')
        except urllib.error.URLError as exc:
            stop(f'Could not reach {self.url}: {exc.reason}. Are you on the UTU network or VPN?')

    def login(self, username, password):
        _, page = self.open('/login')
        token = re.search(r'name="csrftoken" value="([^"]+)"', page)
        if not token:
            stop(f'Could not read the login page at {self.url}/login.')
        form = urllib.parse.urlencode(
            {'username': username, 'password': password, 'csrftoken': token.group(1)}).encode()
        final_url, page = self.open('/login', data=form)
        if final_url.rstrip('/').endswith('/login') or 'Login failed' in page:
            stop('The oTree admin login failed. Run end_session.command --setup '
                 'and type the admin password again.')

    def wide_export(self, session_code=None):
        params = '?' + urllib.parse.urlencode({'session_code': session_code}) if session_code else ''
        if self.rest_key:
            _, text = self.open('/api/export_wide' + params, headers={'otree-rest-key': self.rest_key})
        else:
            final_url, text = self.open('/ExportWide' + params)
            if '/login' in final_url:
                stop('The server sent the login page instead of the data. Run with --setup.')
        return text


def parse_csv(text):
    return list(csv.DictReader(io.StringIO(text)))


def local_time(utc_text):
    """oTree stores start times in UTC, e.g. '2026-12-03 09:14:07.123456'."""
    when = dt.datetime.fromisoformat(utc_text.strip()[:19])
    return when.replace(tzinfo=dt.timezone.utc).astimezone()


def study_sessions(rows):
    """One summary per study session on the server, newest first."""
    sessions = {}
    for row in rows:
        if row.get('session.config.name') != STUDY_CONFIG or row.get('session.is_demo') in TRUE:
            continue
        s = sessions.setdefault(row['session.code'], dict(
            code=row['session.code'], label=row.get('session.label', ''),
            participants=0, started=0, finished=0, first_start=None))
        s['participants'] += 1
        if row.get('participant.time_started_utc'):
            s['started'] += 1
            when = local_time(row['participant.time_started_utc'])
            s['first_start'] = min(filter(None, [s['first_start'], when]))
        s['finished'] += row.get('participant.finished') in TRUE
    never = dt.datetime.min.replace(tzinfo=dt.timezone.utc)
    return sorted(sessions.values(), key=lambda s: s['first_start'] or never, reverse=True)


def describe(s):
    when = s['first_start'].strftime('%a %d.%m.%Y %H:%M') if s['first_start'] else 'not started'
    label = f'   label: {s["label"]}' if s['label'] else ''
    return (f'{s["code"]}   started {when}   {s["participants"]} participants, '
            f'{s["finished"]} finished{label}')


def choose_session(sessions, choose):
    if not sessions:
        stop(f'No {STUDY_CONFIG} sessions on the server yet.')
    if choose:
        say('\nStudy sessions on the server (newest first):')
        for i, s in enumerate(sessions[:10], start=1):
            say(f'  [{i}] {describe(s)}')
        answer = input('Which session? Return = [1]: ').strip() or '1'
        if not answer.isdigit() or not 1 <= int(answer) <= min(10, len(sessions)):
            stop('No such session number.')
        return sessions[int(answer) - 1]
    newest = sessions[0]
    say(f'\nNewest study session: {describe(newest)}')
    if not newest['first_start'] or newest['first_start'].date() != dt.date.today():
        if input('It did not start today. Download it anyway? [y/N]: ').strip().lower() != 'y':
            stop('Nothing downloaded. Run "end_session.command --choose" to pick a session.')
    return newest


def write_read_only(path, text):
    if path.exists():
        path.chmod(stat.S_IRUSR | stat.S_IWUSR)
    path.write_text(text, encoding='utf-8')
    path.chmod(stat.S_IRUSR | stat.S_IRGRP)  # raw exports stay read-only (data management plan)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


# ----------------------------------------------------------------------------- steps

def save_research_data(server, session, stamp):
    code = session['code']
    folder = DATA_DIR / f'{stamp}_{code}'
    folder.mkdir(parents=True, exist_ok=True)
    wide = server.wide_export(code)
    rows = parse_csv(wide)
    files = [folder / f'all_apps_wide_{code}.csv', folder / 'session.json']
    write_read_only(files[0], wide)
    info = dict(
        session_code=code, config_name=STUDY_CONFIG, label=session['label'],
        first_start_local=session['first_start'].isoformat() if session['first_start'] else None,
        participants=len(rows),
        finished=sum(r.get('participant.finished') in TRUE for r in rows),
        server=server.url,
    )
    write_read_only(files[1], json.dumps(info, indent=2) + '\n')
    write_read_only(folder / 'SHA256SUMS.txt', ''.join(f'{sha256(p)}  {p.name}\n' for p in files))
    say(f'\nResearch data saved to {folder.relative_to(REPO)}/  '
        f'({len(rows)} participants, {files[0].stat().st_size:,} bytes)')
    return folder, rows, info


def payment_eur(row):
    """Exactly what oTree shows on the final page: points x rate in floating point,
    rounded half up to cents, plus the show-up fee (otree/currency.py)."""
    points = float(row['participant.payoff'] or 0)
    rate = float(row['session.config.real_world_currency_per_point'])
    bonus = Decimal.from_float(points * rate).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)
    return bonus + Decimal(row['session.config.participation_fee']).quantize(Decimal('0.01'))


def save_payments(rows, session, stamp):
    payments = sorted((r['participant.code'], payment_eur(r))
                      for r in rows if r.get('participant.finished') in TRUE)
    PAYMENTS_DIR.mkdir(exist_ok=True)
    path = PAYMENTS_DIR / f'{stamp}_{session["code"]}_payments.csv'
    if path.exists():
        path.chmod(stat.S_IRUSR | stat.S_IWUSR)
    path.write_text('participant_code,total_payment_eur\n'
                    + ''.join(f'{c},{a:.2f}\n' for c, a in payments), encoding='utf-8')
    return path, payments


def report_payments(session, rows, payments):
    started = sum(bool(r.get('participant.time_started_utc')) for r in rows)
    total = sum((a for _, a in payments), Decimal('0'))
    say()
    say('=' * 46)
    say(f'  PAYMENT LIST   session {session["code"]}')
    say('=' * 46)
    say(f'  {"#":>3}  {"PAYMENT CODE":<14}{"EUR":>10}    paid')
    for i, (code, amount) in enumerate(payments, start=1):
        say(f'  {i:>3}  {code.upper():<14}{amount:>10.2f}    [ ]')
    say('-' * 46)
    say(f'  {"TOTAL":<19}{total:>10.2f}')
    say('=' * 46)
    problems = []
    if len(payments) < started:
        problems.append(f'{started - len(payments)} of the {started} people who started are not on '
                        'the final page yet. Check the Monitor, then double-click again.')
    outside = [c for c, a in payments if not MIN_EUR <= a <= MAX_EUR]
    if outside:
        problems.append(f'Amounts outside {MIN_EUR:.0f}-{MAX_EUR:.0f} EUR for: {", ".join(outside)}')
    for p in problems:
        say(f'  WARNING: {p}')
    if not problems:
        say(f'  OK: {len(payments)} participants, all between {MIN_EUR:.0f} and {MAX_EUR:.0f} EUR.')


def git(*args, check=True):
    result = subprocess.run(['git', '-C', str(DATA_DIR), *args], capture_output=True, text=True)
    if check and result.returncode != 0:
        stop(f'git {" ".join(args)} failed: {(result.stderr or result.stdout).strip()}')
    return result


DATA_README = """# Panel lab experiment: research data archive

Raw oTree exports, one folder per lab session, one commit per session.
Restricted personal data (pseudonymised). Written by end_session.command.

- Keep this repository on UTU storage only (gitlab.utu.fi or a UTU network drive).
  Never push it to GitHub or any service outside UTU: participants were told their
  data stay on University of Turku servers in Finland.
- Never edit the raw files. Derive cleaned data with scripts, in new files.
- No payment lists here. They are deleted after reconciliation.
- Delete or anonymise when the data management plan says so, including the remote.
"""


def blocked_host(remote):
    lowered = remote.lower()
    return next((host for host in BLOCKED_GIT_HOSTS if host in lowered), None)


def ensure_data_repository(remote):
    if not (DATA_DIR / '.git').exists():
        DATA_DIR.mkdir(exist_ok=True)
        git('init', '-b', 'main')
        (DATA_DIR / 'README.md').write_text(DATA_README, encoding='utf-8')
        git('add', 'README.md')
        git('commit', '-m', 'Start the research data archive')
        say('Started a separate git repository in data/ for the research data.')
    if remote:
        current = git('remote', 'get-url', ARCHIVE_REMOTE, check=False)
        if current.returncode != 0:
            git('remote', 'add', ARCHIVE_REMOTE, remote)
        elif current.stdout.strip() != remote:
            git('remote', 'set-url', ARCHIVE_REMOTE, remote)


def init_archive():
    """Create data/ as a git repository and push its first commit (no participant data)."""
    remote = os.environ.get('OTREE_DATA_ARCHIVE', saved_config().get('archive_remote', ''))
    if not remote:
        stop('No archive remote saved yet. Run with --setup first.')
    host = blocked_host(remote)
    if host:
        stop(f'{host} is outside UTU; participants were told their data stay on UTU servers in Finland.')
    ensure_data_repository(remote)
    pushed = git('push', '--quiet', '--set-upstream', ARCHIVE_REMOTE, 'main', check=False)
    if pushed.returncode != 0:
        stop(f'push to {remote} failed: {(pushed.stderr or pushed.stdout).strip()}')
    say(f'data/ is a git repository and its first commit is in the archive: {remote}')


def archive_in_git(config, folder, info):
    remote = config.get('archive_remote', '')
    host = blocked_host(remote) if remote else None
    if host:
        say(f'\nWARNING: not using the archive remote {remote}: {host} is outside UTU, and '
            'participants were told their data stay on UTU servers in Finland.')
        remote = ''
    ensure_data_repository(remote)

    git('add', '--', folder.name)
    if git('diff', '--cached', '--quiet', check=False).returncode == 0:
        say(f'\ndata/{folder.name} is unchanged since the last commit.')
    else:
        message = (f'Session {info["session_code"]}: {(info["first_start_local"] or "")[:16]}, '
                   f'{info["participants"]} participants, {info["finished"]} finished')
        git('commit', '-m', message)
        say(f'\nVersioned in data/ as commit {git("rev-parse", "--short", "HEAD").stdout.strip()}: {message}')

    if not remote:
        if not host:
            say('No archive remote set, so the data are versioned on this computer only. '
                'Run with --setup to add the gitlab.utu.fi project.')
        return
    pushed = git('push', '--quiet', ARCHIVE_REMOTE, 'main', check=False)
    if pushed.returncode == 0:
        say(f'Pushed to the UTU archive: {remote}')
    else:
        say(f'WARNING: push to {remote} failed: {(pushed.stderr or pushed.stdout).strip()}')
        say('The commit is safe in data/. On the UTU network or VPN, retry with:  git -C data push')


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--choose', action='store_true', help='pick a session from a list')
    parser.add_argument('--setup', action='store_true', help='change the saved server, login or archive')
    parser.add_argument('--no-open', action='store_true', help='do not open the payment CSV')
    parser.add_argument('--init-archive', action='store_true',
                        help='only create data/ as a git repository and push it to the saved archive')
    args = parser.parse_args()
    if args.init_archive:
        init_archive()
        return

    say('End of session: download data and payment list')
    say('----------------------------------------------')
    config = load_config(args.setup)
    say(f'Server: {config["server_url"]}')
    server = Server(config)
    session = choose_session(study_sessions(parse_csv(server.wide_export())), args.choose)
    start = session['first_start'] or dt.datetime.now().astimezone()
    stamp = start.strftime('%Y-%m-%d_%H%M')

    folder, rows, info = save_research_data(server, session, stamp)
    payment_path, payments = save_payments(rows, session, stamp)
    report_payments(session, rows, payments)
    say(f'\nPayment list saved to {payment_path.relative_to(REPO)}')
    archive_in_git(config, folder, info)

    say()
    say('Done. The public code repository is untouched: data/ and payments/ are git-ignored there.')
    say('After paying everyone, delete the payment CSV and shred the slips.')
    if not args.no_open and sys.platform == 'darwin':
        subprocess.run(['open', str(payment_path)], check=False)


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        stop('cancelled')
