#!/bin/zsh
# Double-click to rebuild every printable PDF in lab_materials/ (needs MacTeX).
# The narrated projector audio is rebuilt separately: 04_projector/build_welcome.command.
cd "${0:A:h}" || exit 1
failed=0
for tex in 01_protocol/lab_protocol.tex 02_seat_numbers/istumapaikat.tex 02_seat_numbers/poytanumerot.tex \
           03_signs/kyltit.tex 04_projector/tervetuloa_slides.tex 05_invitation/kutsu.tex; do
  dir="${tex:h}"; file="${tex:t}"
  printf '%-40s ' "$tex"
  if (cd "$dir" && latexmk -pdf -interaction=nonstopmode -halt-on-error "$file" >/dev/null 2>&1); then
    (cd "$dir" && latexmk -c "$file" >/dev/null 2>&1)
    echo "ok"
  else
    echo "FAILED (see $dir/${file:r}.log)"
    failed=1
  fi
done
echo
read "?Press Return to close this window."
exit $failed
