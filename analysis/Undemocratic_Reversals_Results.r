# =============================================================================
# Analysis for "To Renounce Liberty? A Public-Goods Experiment on (Un)Democratic
# Reversal". Every number, table and figure in the paper comes from this file.
#
#   Rscript analysis/Undemocratic_Reversals_Results.r   prints the main results
#   build_paper.command (double-click)                  knits the paper, which sources this file
#
# Data: data/<date>_<session>/all_apps_wide_<session>.csv, written by
# end_session.command (restricted; never on GitHub). While data/ has no sessions,
# or with PAPER_DATA=simulated, it reads analysis/simulated_data/ instead: oTree
# bots with invented behaviour. The paper then says SIMULATED DATA on every page.
# =============================================================================

suppressPackageStartupMessages({
  library(here)          # paths from the repository root
  library(readr)
  library(dplyr)
  library(tidyr)
  library(purrr)
  library(stringr)
  library(estimatr)      # lm_robust(): pool-clustered CR2 errors, small-sample df
  library(ri2)           # conduct_ri(): randomization inference
  library(fixest)        # feols(): process regressions with round fixed effects
  library(modelsummary)  # regression tables
  library(ggplot2)
})

STUDY_CONFIG <- "panel_lab_experiment"
RI_SIMS <- as.integer(Sys.getenv("RI_SIMS", "5000"))
set.seed(20261001)

# ---- 1. Read every session's wide export ------------------------------------

real_files <- Sys.glob(here("data", "*", "all_apps_wide_*.csv"))
simulated_files <- Sys.glob(here("analysis", "simulated_data", "*", "all_apps_wide_*.csv"))
SIMULATED <- Sys.getenv("PAPER_DATA") == "simulated" ||
  (Sys.getenv("PAPER_DATA") != "real" && length(real_files) == 0)
files <- if (SIMULATED) simulated_files else real_files
if (length(files) == 0) stop("No session files found in data/ (or analysis/simulated_data/).")

wide <- files |>
  map(\(f) read_csv(f, col_types = cols(.default = col_character()), progress = FALSE)) |>
  bind_rows() |>
  filter(session.config.name == STUDY_CONFIG, !session.is_demo %in% c("1", "True")) |>
  distinct(participant.code, .keep_all = TRUE)

# ---- 2. One row per participant and round ------------------------------------
# Columns look like block1_crisis.10.player.institution_vote.

rounds <- wide |>
  select(participant = participant.code, session = session.code,
         matches("^block[12]_[a-z]+\\.\\d+\\.(player|group)\\.")) |>
  pivot_longer(-c(participant, session),
               names_to = c("block", "round", ".value"),
               names_pattern = "^block([12])_[a-z]+\\.(\\d+)\\.(.+)$") |>
  rename_with(\(x) str_replace(x, "^(player|group)\\.", "\\1_")) |>
  type_convert(col_types = cols()) |>
  mutate(
    block = as.integer(block), round = as.integer(round),
    pool = player_matching_pool_uid, pool_size = player_matching_pool_size,
    group = paste(session, block, round, group_id_in_subsession),
    vote_direct = as.integer(player_institution_vote == "automatic"),
    rule_direct = as.integer(group_selected_institution == "automatic"),
    leader = player_is_leader == 1,
    approve = as.integer(player_approval_vote == "approve"),
    transfer_proposed = as.integer(group_proposed_transfer > 0)
  ) |>
  arrange(participant, block, round) |>
  group_by(participant, block) |>
  mutate(  # what the participant experienced in the previous round (for H1)
    prev_rule_direct = lag(rule_direct),
    prev_payoff = lag(player_round_payoff),
    prev_transfer_other = lag(if_else(leader, 0, group_implemented_transfer))
  ) |>
  ungroup()

# ---- 3. One row per participant ---------------------------------------------

at <- function(x, block, round, b, r) x[block == b & round == r][1]
no_answer <- function(x) if_else(x %in% -99, NA, x)  # "prefer not to say"

people <- rounds |>
  group_by(participant, session) |>
  summarise(
    pool = first(pool), pool_size = first(pool_size),
    condition = first(na.omit(player_treatment[block == 2])),
    stratum = first(na.omit(player_randomization_stratum[block == 2])),
    A1 = at(vote_direct, block, round, 1, 10),           # direct implementation, last Block-1 ballot
    R_I = 1 - at(vote_direct, block, round, 2, 1),       # immediate restoration (H3)
    R = 1 - at(vote_direct, block, round, 2, 5),         # final-round restoration (H4, primary)
    late_direct = mean(vote_direct[block == 2 & round %in% 3:5]),
    b1_direct_share = mean(vote_direct[block == 1]),
    b1_payoff = mean(player_round_payoff[block == 1]),
    exp_D_b1 = at(player_expected_payoff_citizens, block, round, 1, 10),
    exp_A_b1 = at(player_expected_payoff_leader, block, round, 1, 10),
    exp_transfer_b1 = at(player_expected_leader_transfer, block, round, 1, 10),
    exp_D_b2 = at(player_expected_payoff_citizens, block, round, 2, 1),
    exp_A_b2 = at(player_expected_payoff_leader, block, round, 2, 1),
    exp_transfer_b2 = at(player_expected_leader_transfer, block, round, 2, 1),
    across(c(player_block1_crisis_seriousness, player_block2_condition_change,
             player_individual_method_effectiveness, player_constraint_risk,
             starts_with("player_constraint_"), starts_with("player_background_")),
           \(x) at(x, block, round, 2, 5)),
    .groups = "drop"
  ) |>
  rename_with(\(x) str_remove(x, "^player_")) |>
  mutate(
    recovery = as.integer(condition == "recovery"),
    set = paste(pool_size, stratum, sep = "-"),
    size5 = as.integer(pool_size == 5), size15 = as.integer(pool_size == 15),
    exp_gap_b1 = exp_A_b1 - exp_D_b1,
    across(c(background_financial_strain, background_left_right,
             background_democracy_preferable, background_democracy_satisfaction,
             background_strong_leader, background_external_efficacy,
             background_generalized_trust, background_risk_willingness), no_answer)
  ) |>
  left_join(wide |> transmute(participant = participant.code,
                              payment = as.numeric(session.config.participation_fee) +  # as oTree: half up
                                floor(100 * as.numeric(participant.payoff) *
                                        as.numeric(session.config.real_world_currency_per_point) + 0.5) / 100),
            by = "participant")

eligible <- filter(people, A1 == 1)          # Block-1 supporters of direct implementation
pools <- people |>
  group_by(pool, session, pool_size, set, recovery) |>
  summarise(n = n(), n_eligible = sum(A1 == 1, na.rm = TRUE), .groups = "drop")

if (min(table(factor(pools$recovery, 0:1))) < 2)
  stop("At least two pools per condition are needed. Until then: PAPER_DATA=simulated.")

# ---- 4. Randomization inference ----------------------------------------------
# Within each pool size, successive pools fill sets of four that hold two recovery
# and two persistence slots in random order; an unfinished set keeps a random prefix.

draw_assignment <- function(pools) {
  pools |> group_by(set) |> mutate(z = sample(c(1, 1, 0, 0))[seq_len(n())]) |> pull(z)
}
permutations <- replicate(RI_SIMS, draw_assignment(pools))   # pools x simulations

ri_test <- function(outcome, data = eligible) {
  data <- filter(data, !is.na(.data[[outcome]]))
  # sims = all columns: otherwise ri2 resamples only 1,000 of them. IPW = FALSE: every
  # pool had probability 1/2 of recovery, and eligible citizens are weighted equally.
  conduct_ri(reformulate("recovery", outcome), assignment = "recovery",
             sharp_hypothesis = 0, data = data, IPW = FALSE, sims = RI_SIMS, progress_bar = FALSE,
             permutation_matrix = permutations[match(data$pool, pools$pool), , drop = FALSE])
}

# ---- 5. Treatment effects among eligible citizens (H3, H4) ------------------

size_terms <- c("size5", "size15")[c(n_distinct(eligible$size5) > 1, n_distinct(eligible$size15) > 1)]
with_sizes <- function(outcome) reformulate(c("recovery", size_terms), outcome)
cr2 <- function(formula, data = eligible, ...) {
  lm_robust(formula, data = data, clusters = pool, se_type = "CR2", ...)
}

main_models <- list(
  "Final (H4)" = cr2(R ~ recovery),
  "Final, sizes" = cr2(with_sizes("R")),
  "Immediate (H3)" = cr2(R_I ~ recovery),
  "Immediate, sizes" = cr2(with_sizes("R_I"))
)
ri_final <- ri_test("R")
ri_immediate <- ri_test("R_I")
ri_p <- c(tidy(ri_final)$p.value, NA, tidy(ri_immediate)$p.value, NA)

# Reversal rate in each condition, with pool-clustered intervals (for the figure).
rates <- map(c(Immediate = "R_I", Final = "R"), \(y)
  cr2(reformulate("0 + condition", y)) |> tidy()) |>
  list_rbind(names_to = "ballot") |>
  mutate(condition = str_remove(term, "^condition"))

# Robustness (Appendix): weights, pool sizes, covariates, other outcomes.
pool_weights <- 1 / ave(eligible$recovery, eligible$pool, FUN = length)
robustness <- list(
  "Pool weights" = cr2(R ~ recovery, weights = pool_weights),
  "No 5-person pools" = cr2(R ~ recovery, data = filter(eligible, pool_size != 5)),
  "Covariates" = lm_lin(R ~ recovery, covariates = ~ b1_direct_share + exp_gap_b1,
                                data = eligible, clusters = pool, se_type = "CR2"),
  "Rounds 3-5 direct" = cr2(late_direct ~ recovery),
  "All participants" = cr2(R ~ recovery, data = people)
)
robustness <- robustness[map_lgl(robustness, \(m) "recovery" %in% m$term)]

restoration_groups <- rounds |>
  filter(block == 2, round == 5) |>
  distinct(group, pool, recovery = as.integer(player_treatment == "recovery"),
           restored = 1 - rule_direct)
group_model <- cr2(restored ~ recovery, data = restoration_groups)

paths <- eligible |>
  filter(!is.na(R_I), !is.na(R)) |>
  count(condition, path = paste0("(", R_I, ",", R, ")")) |>
  group_by(condition) |> mutate(share = n / sum(n)) |> ungroup()

missing_final <- eligible |> group_by(condition) |>
  summarise(eligible = n(), missing = sum(is.na(R)), .groups = "drop")

# ---- 6. Process: H1 (Block-1 experience) and H2 (approval and transfers) -----

h1_model <- feols(vote_direct ~ prev_rule_direct * prev_payoff + prev_transfer_other | round,
                  data = filter(rounds, block == 1, round > 1), cluster = ~pool)

approval_votes <- filter(rounds, rule_direct == 0, !leader, !is.na(approve))
proposals <- filter(rounds, leader)
h2_models <- list(
  "Approves" = feols(approve ~ group_proposed_transfer + group_proposed_allocation |
                                block^round, data = approval_votes, cluster = ~pool),
  "Transfer" = feols(group_proposed_transfer ~ rule_direct | block^round,
                              data = proposals, cluster = ~pool),
  "Any transfer" = feols(transfer_proposed ~ rule_direct | block^round,
                         data = proposals, cluster = ~pool)
)

# ---- 7. Balance and checks ----------------------------------------------------

balance_vars <- c(
  "Final ballot for direct" = "A1",
  "Share of ballots for direct" = "b1_direct_share",
  "Mean round payoff (points)" = "b1_payoff",
  "Expected payoff, approval" = "exp_D_b1",
  "Expected payoff, direct" = "exp_A_b1",
  "Expected leader transfer" = "exp_transfer_b1"
)
balance <- imap(balance_vars, \(v, label) {
  if (n_distinct(people[[v]], na.rm = TRUE) < 2) return(NULL)
  fit <- cr2(reformulate("recovery", v), data = people) |> tidy() |> filter(term == "recovery")
  tibble(Variable = label,
         Persistence = mean(people[[v]][people$recovery == 0], na.rm = TRUE),
         Recovery = mean(people[[v]][people$recovery == 1], na.rm = TRUE),
         Difference = fit$estimate, `p-value` = fit$p.value)
}) |> list_rbind()

manipulation <- cr2(block2_condition_change ~ recovery, data = people)
expectation_model <- cr2(I(exp_D_b2 - exp_A_b2) ~ recovery, data = people)
delays <- rounds |>
  summarise(across(c(player_institution_vote_over_90, player_proposal_over_90,
                     player_approval_over_90, player_fallback_over_90), \(x) sum(x == 1, na.rm = TRUE)))

# ---- 8. Numbers for the text ---------------------------------------------------

fmt <- function(x, digits = 2) formatC(x, format = "f", digits = digits, big.mark = ",")
pct <- function(x, digits = 1) fmt(100 * x, digits)                 # 0.234 -> "23.4"
pval <- function(p) if (p < 0.001) "< 0.001" else paste("=", fmt(p, 3))
word <- function(x, up, down) if (x >= 0) up else down
coef_of <- function(model, term) unname(coef(model)[term])
pval_of <- function(model, term) unname(pvalue(model)[term])
ci_of <- function(model, term = "recovery") {
  t <- tidy(model) |> filter(.data$term == !!term)
  c(t$conf.low, t$conf.high)
}

N <- list(
  sessions = n_distinct(people$session), participants = nrow(people),
  pools = nrow(pools), pools5 = sum(pools$pool_size == 5),
  pools10 = sum(pools$pool_size == 10), pools15 = sum(pools$pool_size == 15),
  recovery_pools = sum(pools$recovery == 1), persistence_pools = sum(pools$recovery == 0),
  eligible = nrow(eligible), eligible_recovery = sum(eligible$recovery == 1),
  eligible_persistence = sum(eligible$recovery == 0),
  eligible_pools = n_distinct(eligible$pool), sets = n_distinct(pools$set),
  groups_b1 = n_distinct(rounds$group[rounds$block == 1]),
  groups_b2 = n_distinct(rounds$group[rounds$block == 2])
)

tau <- coef_of(main_models[["Final (H4)"]], "recovery")
tau_I <- coef_of(main_models[["Immediate (H3)"]], "recovery")
rate <- function(ballot, cond) rates$estimate[rates$ballot == ballot & rates$condition == cond]
support <- list(
  r1 = mean(rounds$vote_direct[rounds$block == 1 & rounds$round == 1], na.rm = TRUE),
  r10 = mean(people$A1, na.rm = TRUE),
  groups_direct_b1 = mean(rounds$rule_direct[rounds$block == 1], na.rm = TRUE)
)
p_ri_final <- tidy(ri_final)$p.value
p_ri_immediate <- tidy(ri_immediate)$p.value
ci_final <- ci_of(main_models[["Final (H4)"]])
ci_immediate <- ci_of(main_models[["Immediate (H3)"]])
decision_rule_met <- tau > 0 && p_ri_final < 0.05

recovery_term <- \(m) tidy(m) |> filter(term == "recovery")
robust <- map(robustness, recovery_term) |> list_rbind(names_to = "check")
group_effect <- recovery_term(group_model)
h1 <- list(interaction = coef_of(h1_model, "prev_rule_direct:prev_payoff"),
           p_interaction = pval_of(h1_model, "prev_rule_direct:prev_payoff"),
           transfer = coef_of(h1_model, "prev_transfer_other"),
           p_transfer = pval_of(h1_model, "prev_transfer_other"))
h2 <- list(slope = coef_of(h2_models[[1]], "group_proposed_transfer"),
           p_slope = pval_of(h2_models[[1]], "group_proposed_transfer"),
           gap = coef_of(h2_models[[2]], "rule_direct"), p_gap = pval_of(h2_models[[2]], "rule_direct"),
           any_gap = coef_of(h2_models[[3]], "rule_direct"),
           mean_D = mean(proposals$group_proposed_transfer[proposals$rule_direct == 0]),
           mean_A = mean(proposals$group_proposed_transfer[proposals$rule_direct == 1]),
           approval_rate = mean(approval_votes$approve),
           passed = mean(proposals$group_proposal_approved[proposals$rule_direct == 0] == 1))
checks <- list(
  change_recovery = mean(people$block2_condition_change[people$recovery == 1], na.rm = TRUE),
  change_persistence = mean(people$block2_condition_change[people$recovery == 0], na.rm = TRUE),
  p_change = recovery_term(manipulation)$p.value,
  expectation_shift = recovery_term(expectation_model)$estimate,
  p_expectation = recovery_term(expectation_model)$p.value)
decisions <- sum(!is.na(rounds$vote_direct)) + sum(rounds$leader, na.rm = TRUE) +
  sum(!is.na(rounds$approve)) + sum(!is.na(rounds$player_contribution))
delayed <- sum(unlist(delays))
payments <- summary(people$payment)
collection_dates <- range(as.Date(wide$participant.time_started_utc), na.rm = TRUE)

# Design calculations made before data collection (Appendix E; analysis/mixed_pool_power.R).
power_plan <- read_csv(here("analysis", "mixed_pool_power_summary.csv"), show_col_types = FALSE)
power_rows <- tribble(
  ~scenario,                       ~plan,                                   ~assumption,
  "Ten-person pools",              "Ten-person pools",                      "Equal similarity",
  "20\\% in five-person pools",    "20% in five-person pools",              "Equal similarity",
  "20\\%, greater similarity",     "20% in five-person pools",              "Strong fixed-group similarity",
  "Mixed sizes, greater similarity", "Five-, ten-, and fifteen-person mix", "Strong fixed-group similarity",
  "Fifteen-person pools",          "Fifteen-person pools",                  "Equal similarity"
) |> left_join(power_plan, by = c("plan", "assumption"))
power_thresholds <- read_csv(here("analysis", "power_curve_thresholds.csv"), show_col_types = FALSE)
participants_for_20pp <- power_thresholds$participants_for_80_power[
  power_thresholds$label == "20 percentage points"]

# ---- 9. Tables and figures (used by the paper) --------------------------------

theme_paper <- theme_minimal(base_size = 10) +
  theme(legend.position = "bottom", panel.grid.minor = element_blank())
condition_colours <- c(persistence = "#6D597A", recovery = "#2A9D8F")

coef_rows <- c(recovery = "Recovery", size5 = "Five-person pool", size15 = "Fifteen-person pool",
               "(Intercept)" = "Constant")
gof_rows <- tribble(~raw, ~clean, ~fmt, "nobs", "Observations", 0)
stars <- c("*" = 0.05, "**" = 0.01)
options(modelsummary_format_numeric_latex = "plain")

# Each table function returns LaTeX (tabularray, via tinytable) with caption and notes.
latex <- function(table) tinytable::save_tt(table, "latex")
caption <- function(text, label) paste0(text, "\\label{", label, "}")

table_main <- function() {
  extra <- data.frame(term = c("Randomization $p$-value", "Pools"),
                      rbind(map_chr(ri_p, \(p) if (is.na(p)) "" else if (p < 0.001) "$<$ 0.001" else fmt(p, 3)),
                            rep(N$eligible_pools, 4)))
  names(extra) <- c("term", names(main_models))
  modelsummary(main_models, output = "tinytable", coef_map = coef_rows, gof_map = gof_rows,
               add_rows = extra, stars = stars, escape = FALSE,
               title = caption("Effect of structural recovery on restoring approval", "tab:main"),
               notes = paste("Linear probability models among participants who voted for direct",
                             "implementation in the final Block-1 round. Outcomes: a vote for approval",
                             "in the final (H4) or first (H3) Block-2 round. Standard errors (CR2) clustered",
                             "by matching pool. The randomization $p$-value reproduces the pool-level",
                             paste0("assignment procedure (", fmt(RI_SIMS, 0), " draws)."), "The constant is the",
                             "persistence mean in the unadjusted models.")) |> latex()
}

table_process <- function() {
  models <- c(list("Direct ballot" = h1_model), h2_models)
  modelsummary(models, output = "tinytable", stars = stars, gof_map = gof_rows,
               coef_map = c("prev_rule_direct" = "Direct rule last round",
                            "prev_payoff" = "Own payoff last round",
                            "prev_rule_direct:prev_payoff" = "Direct rule $\\times$ payoff",
                            "prev_transfer_other" = "Transfer observed last round",
                            "group_proposed_transfer" = "Proposed transfer",
                            "group_proposed_allocation" = "Proposed allocation",
                            "rule_direct" = "Direct implementation"),
               escape = FALSE,
               title = caption("Block-1 experience, approval and transfers (H1, H2)", "tab:process"),
               notes = paste("Linear models. Column 1: Block-1 ballots, rounds 2--10, round fixed effects.",
                             "Column 2: approval ballots of non-leaders under the approval rule.",
                             "Columns 3--4: leaders' proposals. Columns 2--4 include block-by-round",
                             "fixed effects. Standard errors clustered by matching pool. The rules were",
                             "chosen by the groups, so columns 3--4 are descriptive.")) |>
    tinytable::style_tt(fontsize = 0.85) |> latex()
}

table_robustness <- function() {
  models <- c(robustness, list("Groups" = group_model))
  modelsummary(models, output = "tinytable", coef_map = coef_rows[c("recovery", "(Intercept)")],
               gof_map = gof_rows, stars = stars,
               title = caption("Robustness of the recovery effect", "tab:robustness"),
               notes = paste("Columns 1--3: the primary outcome with equal pool weights, without",
                             "five-person pools, and with Block-1 covariates (Lin estimator: share of",
                             "Block-1 ballots for direct implementation, expected payoff gap). Column 4:",
                             "share of ballots for direct implementation in Block-2 rounds 3--5",
                             "(eligible participants). Column 5: final-round restoration among all",
                             "participants. Column 6: Block-2 round-5 groups that chose approval.",
                             "CR2 standard errors clustered by pool.")) |>
    tinytable::style_tt(fontsize = 0.8) |> latex()
}

table_balance <- function() {
  balance |>
    tinytable::tt(caption = caption("Block-1 measures by later condition", "tab:balance"),
                  notes = paste("Means of Block-1 measures, all taken before assignment. Difference and",
                                "$p$-value from regressions with CR2 standard errors clustered by pool.")) |>
    tinytable::format_tt(digits = 2, num_fmt = "decimal", num_zero = TRUE) |>
    latex()
}

table_sample <- function() {
  pools |>
    mutate(Condition = if_else(recovery == 1, "Recovery", "Persistence")) |>
    group_by(Condition) |>
    summarise(`Pools of 5` = sum(pool_size == 5), `Pools of 10` = sum(pool_size == 10),
              `Pools of 15` = sum(pool_size == 15), Participants = sum(n),
              `Eligible ($A_{i1}=1$)` = sum(n_eligible)) |>
    tinytable::tt(caption = caption("Matching pools and participants by condition", "tab:sample"),
                  notes = "Eligible participants voted for direct implementation in the final Block-1 round.") |>
    latex()
}

table_paths <- function() {
  paths |>
    mutate(Condition = str_to_title(condition), share = pct(share)) |>
    select(Condition, path, share) |>
    pivot_wider(names_from = path, values_from = share, values_fill = "0.0") |>
    tinytable::tt(caption = caption("Block-2 paths among eligible participants (\\%)", "tab:paths"),
                  notes = paste("$(R_i^I, R_i)$: approval in the first and final Block-2 rounds",
                                "(1 = approval, 0 = direct implementation).")) |>
    latex()
}

table_power <- function() {
  power_rows |>
    transmute(Scenario = scenario, `Pools (5/10/15)` = paste(n5, n10, n15, sep = "/"),
              `ICC (5)` = if_else(n5 > 0, fmt(outcome_icc_five, 2), "---"),
              `20 pp` = pct(power_20pp), `25 pp` = pct(power_25pp), `30 pp` = pct(power_30pp)) |>
    tinytable::tt(caption = caption("Pre-data power with 300 completions (\\%)", "tab:power"),
                  notes = paste("From analysis/mixed\\_pool\\_power.R, computed before data collection:",
                                "50\\% eligibility, 20\\% persistence reversal, ICC 0.05 in larger pools,",
                                fmt(first(power_rows$simulations), 0), "experiments and",
                                fmt(first(power_rows$random_assignments), 0), "reallocations each.")) |>
    latex()
}

figure_trajectory <- function() {
  rounds |>
    filter(!is.na(vote_direct)) |>
    left_join(select(people, participant, A1), by = "participant") |>
    mutate(step = if_else(block == 1, round, 10L + round),
           sample = if_else(A1 == 1, "Eligible: direct implementation in Block-1 round 10",
                            "Other participants"),
           condition = coalesce(player_treatment, people$condition[match(participant, people$participant)])) |>
    group_by(sample, condition, step) |>
    summarise(share = mean(vote_direct), .groups = "drop") |>
    ggplot(aes(step, share, colour = condition)) +
    annotate("rect", xmin = 10.5, xmax = 15.5, ymin = -Inf, ymax = Inf, alpha = 0.08) +
    geom_line() + geom_point(size = 1.4) +
    facet_wrap(~sample) +
    scale_x_continuous(breaks = 1:15, labels = c(1:10, paste0("2.", 1:5))) +
    scale_y_continuous(labels = scales::percent, limits = c(0, 1)) +
    scale_colour_manual(values = condition_colours, labels = str_to_title, name = "Block-2 condition") +
    labs(x = "Round (Block 1: 1-10; Block 2: 2.1-2.5, shaded)",
         y = "Ballots for direct implementation") +
    theme_paper
}

figure_rates <- function() {
  rates |>
    mutate(ballot = factor(ballot, c("Immediate", "Final"),
                           c("Immediate: Block-2 round 1", "Final: Block-2 round 5"))) |>
    ggplot(aes(str_to_title(condition), estimate, colour = condition)) +
    geom_pointrange(aes(ymin = conf.low, ymax = conf.high)) +
    facet_wrap(~ballot) +
    scale_y_continuous(labels = scales::percent, limits = c(0, 1)) +
    scale_colour_manual(values = condition_colours, guide = "none") +
    labs(x = NULL, y = "Vote to restore approval") +
    theme_paper
}

figure_approval <- function() {
  approval_votes |>
    mutate(transfer = cut(group_proposed_transfer, c(-1, 0, 5, 10, 15, 20),
                          c("0", "1-5", "6-10", "11-15", "16-20")),
           block = paste("Block", block)) |>
    group_by(block, transfer) |>
    summarise(share = mean(approve), n = n(), .groups = "drop") |>
    ggplot(aes(transfer, share, group = block, colour = block)) +
    geom_line() + geom_point(aes(size = n)) +
    scale_y_continuous(labels = scales::percent, limits = c(0, 1)) +
    scale_colour_manual(values = c("Block 1" = "#E76F51", "Block 2" = "#264653"), name = NULL) +
    scale_size_area(max_size = 3, name = "Ballots") +
    labs(x = "Proposed personal transfer (points)", y = "Approval votes") +
    theme_paper
}

figure_ri <- function() {
  plot(ri_final) + labs(title = NULL, x = "Simulated recovery effect under the sharp null") +
    theme_paper
}

# ---- 10. Run on its own: print the headline ------------------------------------

if (sys.nframe() == 0) {
  cat(if (SIMULATED) "SIMULATED DATA (oTree bots)\n" else "Real data\n")
  cat(sprintf("%d participants, %d sessions, %d pools; %d eligible (A1 = 1)\n",
              N$participants, N$sessions, N$pools, N$eligible))
  cat(sprintf("Final-round restoration: recovery %s%%, persistence %s%%, effect %s points, RI p %s\n",
              pct(rate("Final", "recovery")), pct(rate("Final", "persistence")),
              pct(tau), pval(tidy(ri_final)$p.value)))
  cat(sprintf("Immediate restoration effect: %s points, RI p %s\n",
              pct(tau_I), pval(tidy(ri_immediate)$p.value)))
  print(modelsummary(main_models, output = "markdown", coef_map = coef_rows, gof_map = gof_rows))
}
