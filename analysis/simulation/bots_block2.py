"""Behavioural bots for Block 2, used only to simulate data for testing the analysis.

simulate_sessions.py copies this file over block2_reversal/tests.py in a scratch copy
of the oTree project. The built-in recovery effect is invented so that the analysis
has something to find; it is not a prediction and must never be reported as a result.
"""

import random

from otree.api import Bot
from otree.database import db

from . import *


def person(player):
    rng = random.Random(f'{player.participant.code}-traits')
    return dict(
        prefers_direct=rng.uniform(0.25, 0.90),
        generosity=rng.uniform(0.0, 1.0),
        greed=rng.uniform(0.0, 1.0),
    )


def pool_mood(player):
    return random.Random(player.participant.vars['matching_pool_uid']).gauss(0, 0.08)


def answer(rng, low, high, centre, spread=1.0, skip=0.05):
    """A bounded integer survey answer; sometimes skipped (all post-task items are optional)."""
    if rng.random() < skip:
        return None
    return min(high, max(low, round(rng.gauss(centre, spread))))


class PlayerBot(Bot):
    def play_round(self):
        player = self.player
        traits = person(player)
        rng = random.Random(f'{player.participant.code}-b2-{self.round_number}')
        recovery = player.participant.vars['treatment'] == C.TREATMENT_RECOVERY

        if self.round_number == 1:
            yield Block2Intro

        if self.round_number in (1, C.NUM_ROUNDS):
            yield StrategicExpectations, dict(
                expected_payoff_citizens=min(60, max(0, round(rng.gauss(33 if recovery else 26, 5)))),
                expected_payoff_leader=min(60, max(0, round(rng.gauss(34, 6)))),
                expected_leader_transfer=min(20, max(0, round(rng.gauss(6, 4)))),
            )

        was_direct = player.participant.vars['block1_final_vote'] == C.AUTOMATIC
        step = self.round_number - 1
        if was_direct:
            p_restore = (0.30 + 0.05 * step) if recovery else (0.12 + 0.01 * step)
        else:
            p_restore = 0.80 if recovery else 0.55
        p_restore = min(0.97, max(0.03, p_restore - pool_mood(player)))
        vote = C.APPROVAL if rng.random() < p_restore else C.AUTOMATIC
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
            final = dict(
                block1_crisis_seriousness=answer(rng, 1, 5, 4),
                block2_condition_change=answer(rng, 1, 5, 4.3 if recovery else 2.6),
                individual_method_effectiveness=answer(rng, 1, 5, 3.4 if recovery else 2.8),
                constraint_risk=answer(rng, 1, 5, 3),
            )
            for i in range(1, 8):
                final[f'constraint_{i}'] = answer(rng, 1, 7, 4, 1.6)
            yield FinalQuestions, {k: v for k, v in final.items() if v is not None}

            pick = lambda choices: rng.choice(choices)[0]
            yield BackgroundQuestions1, dict(
                background_age_group=pick(C.AGE_GROUP_CHOICES[:4]),
                background_gender=pick(C.GENDER_CHOICES[:2]),
                background_education=pick(C.EDUCATION_CHOICES[1:5]),
                background_financial_strain=answer(rng, 1, 5, 3.4, skip=0.0),
                background_party_vote_2023=pick(C.PARTY_VOTE_2023_CHOICES[:9]),
                background_left_right=answer(rng, 0, 10, 5, 2.3, skip=0.0),
            )
            yield BackgroundQuestions2, dict(
                background_democracy_preferable=answer(rng, 1, 4, 3.5, 0.6, skip=0.0),
                background_democracy_satisfaction=answer(rng, 0, 10, 7, 1.8, skip=0.0),
                background_strong_leader=answer(rng, 1, 4, 1.6, 0.8, skip=0.0),
                background_external_efficacy=answer(rng, 1, 5, 3, skip=0.0),
                background_generalized_trust=answer(rng, 0, 10, 7, 1.8, skip=0.0),
                background_risk_willingness=answer(rng, 0, 10, 5, 2.2, skip=0.0),
            )
