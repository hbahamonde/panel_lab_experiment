#!/usr/bin/env python3
"""Simulate lab sessions with oTree bots, to test the analysis before real data exist.

Runs the real oTree app (in a scratch copy) with the behavioural bots in this
folder, so the exports have exactly the structure of the live server's exports.
Writes one folder per simulated session, laid out like data/ from end_session.command:

    analysis/simulated_data/<date>_<session>/all_apps_wide_<session>.csv

The bots' choice probabilities are invented. The paper marks every page
"SIMULATED DATA" whenever it is built from these files.

Usage (from the repository root):  .venv/bin/python analysis/simulation/simulate_sessions.py
"""

import csv
import datetime as dt
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
OUT = REPO / 'analysis' / 'simulated_data'
HERE = Path(__file__).resolve().parent
OTREE = Path(sys.executable).with_name('otree')

# 300 participants: twelve sessions of 20 (two 10-person pools each), two of 15,
# two of 10 and two of 5, giving 26 ten-, 2 fifteen- and 2 five-person pools.
ROSTERS = [20] * 12 + [15] * 2 + [10] * 2 + [5] * 2


def main():
    scratch = Path(tempfile.mkdtemp(prefix='otree_sim_'))
    project = scratch / 'otree_project'
    shutil.copytree(REPO / 'otree_project', project,
                    ignore=shutil.ignore_patterns('*.sqlite3', '__pycache__', 'staticfiles'))
    shutil.copy(HERE / 'bots_block1.py', project / 'block1_crisis' / 'tests.py')
    shutil.copy(HERE / 'bots_block2.py', project / 'block2_reversal' / 'tests.py')

    env = {k: v for k, v in os.environ.items() if k not in ('DATABASE_URL', 'OTREE_PRODUCTION')}
    env['TREATMENT_ALLOCATION_DB'] = str(scratch / 'allocation_ledger.sqlite3')

    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)

    for i, size in enumerate(ROSTERS, start=1):
        export = scratch / f'export_{i:02d}'
        run = subprocess.run(
            [str(OTREE), 'test', 'panel_lab_experiment', str(size), '--export', str(export)],
            cwd=project, env=env, capture_output=True, text=True,
        )
        if run.returncode != 0:
            sys.exit(f'Session {i} ({size} bots) failed:\n{run.stdout[-3000:]}\n{run.stderr[-3000:]}')
        wide = export / 'all_apps_wide.csv'
        with wide.open(encoding='utf-8-sig') as fh:
            rows = list(csv.DictReader(fh))
        code = rows[0]['session.code']
        started = min(r['participant.time_started_utc'] for r in rows)
        stamp = dt.datetime.fromisoformat(started[:19]).strftime('%Y-%m-%d_%H%M')
        folder = OUT / f'{stamp}_{code}'
        folder.mkdir()
        shutil.copy(wide, folder / f'all_apps_wide_{code}.csv')
        print(f'session {i:2d}: {size:2d} bots -> {folder.relative_to(REPO)}', flush=True)

    shutil.rmtree(scratch)
    (OUT / 'README.md').write_text(
        '# SIMULATED DATA - not participants\n\n'
        'Produced by `analysis/simulation/simulate_sessions.py` with oTree bots whose\n'
        'choices follow invented probabilities. Used only to test the analysis and the\n'
        'paper before real sessions exist. Never report anything computed from these files.\n',
        encoding='utf-8',
    )
    print(f'Done: {len(ROSTERS)} sessions, {sum(ROSTERS)} simulated participants in {OUT.relative_to(REPO)}')


if __name__ == '__main__':
    main()
