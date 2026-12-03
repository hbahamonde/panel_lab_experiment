#!/bin/zsh
# Double-click to rebuild the results paper from every session in data/.
# knitr runs analysis/Undemocratic_Reversals_Results.r inside paper/Undemocratic_Reversals_Results.Rnw,
# then LaTeX builds paper/Undemocratic_Reversals_Results.pdf and opens it.
# While data/ has no sessions, it uses the simulated sessions in analysis/simulated_data
# and prints SIMULATED DATA on every page. Force either one from Terminal:
#   PAPER_DATA=simulated ./build_paper.command      PAPER_DATA=real ./build_paper.command

cd "${0:A:h}/paper" || exit 1
clear
echo "Building the paper (about a minute)..."

Rscript -e '
  pkgs <- c("knitr", "here", "readr", "dplyr", "tidyr", "purrr", "stringr", "estimatr",
            "ri2", "fixest", "modelsummary", "tinytable", "ggplot2", "scales")
  missing <- setdiff(pkgs, rownames(installed.packages()))
  if (length(missing)) install.packages(missing, repos = "https://cloud.r-project.org")
  knitr::knit("Undemocratic_Reversals_Results.Rnw", quiet = TRUE)
' && latexmk -pdf -interaction=nonstopmode -halt-on-error Undemocratic_Reversals_Results.tex > latexmk.log 2>&1
status=$?

if [ $status -eq 0 ]; then
  latexmk -c Undemocratic_Reversals_Results.tex > /dev/null 2>&1
  rm -f latexmk.log
  echo "Done: paper/Undemocratic_Reversals_Results.pdf"
  open Undemocratic_Reversals_Results.pdf
else
  echo "FAILED. The last lines of the log:"
  tail -25 latexmk.log 2>/dev/null
fi
echo
read "?Press Return to close this window."
exit $status
