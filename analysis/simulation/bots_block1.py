"""Behavioural bots for Block 1, used only to simulate data for testing the analysis.

simulate_sessions.py copies this file over block1_crisis/tests.py in a scratch copy
of the oTree project. The choice probabilities below are invented; they are not
estimates and must never be reported as results.
"""

import random

from otree.api import Bot
from otree.database import db

from . import *


def person(player):
    """Stable traits per participant, drawn once from the participant code."""
    rng = random.Random(f'{player.participant.code}-traits')
    return dict(
        prefers_direct=rng.uniform(0.25, 0.90),
        generosity=rng.uniform(0.0, 1.0),
        greed=rng.uniform(0.0, 1.0),
    )


def pool_mood(player):
    """A shared shock per matching pool, so outcomes are correlated within pools."""
    return random.Random(player.participant.vars['matching_pool_uid']).gauss(0, 0.08)


class PlayerBot(Bot):
    def play_round(self):
        player = self.player
        traits = person(player)
        rng = random.Random(f'{player.participant.code}-b1-{self.round_number}')

        if self.round_number == 1:
            yield Block1Intro
            yield PracticeIntro
            yield PracticeGroupChoice, dict(practice_allocation=10, practice_transfer=5)
            yield PracticeApproval, dict(practice_approval=C.APPROVE)
            yield PracticeIndividualChoice, dict(practice_contribution=10)
            yield Comprehension, dict(
                comprehension_1='same', comprehension_2='three',
                comprehension_3='fallback', comprehension_4='no',
                comprehension_5='selected',
            )

        if self.round_number == C.NUM_ROUNDS:
            yield StrategicExpectations, dict(
                expected_payoff_citizens=min(60, max(0, round(rng.gauss(26, 5)))),
                expected_payoff_leader=min(60, max(0, round(rng.gauss(34, 6)))),
                expected_leader_transfer=min(20, max(0, round(rng.gauss(6, 4)))),
            )

        drift = 0.015 * (self.round_number - 1)
        p_direct = min(0.97, max(0.03, traits['prefers_direct'] + pool_mood(player) + drift))
        vote = C.AUTOMATIC if rng.random() < p_direct else C.APPROVAL
        yield InstitutionVote, dict(institution_vote=vote)

        # Wait pages change player and group; drop the bot's cached copies before reading them.
        db.expire_all()
        direct = self.group.selected_institution == C.AUTOMATIC
        if self.player.is_leader:
            allocation = rng.randint(6, 20)
            wants_transfer = rng.random() < (0.30 + 0.45 * traits['greed']) * (1.0 if direct else 0.6)
            transfer = rng.randint(1, min(C.MAX_PERSONAL_TRANSFER, 5 * allocation)) if wants_transfer else 0
            yield LeaderProposal, dict(proposed_allocation=allocation, proposed_transfer=transfer)

        if not direct and not self.player.is_leader:
            p_approve = 0.95 - 0.04 * self.group.proposed_transfer
            yield ApprovalVote, dict(
                approval_vote=C.APPROVE if rng.random() < p_approve else C.REJECT
            )

        db.expire_all()
        if not direct and not self.group.proposal_approved:
            yield FallbackAllocation, dict(
                contribution=min(20, max(0, round(rng.gauss(4 + 8 * traits['generosity'], 3))))
            )

        yield RoundResults
        if self.round_number == C.NUM_ROUNDS:
            yield Block1Complete
