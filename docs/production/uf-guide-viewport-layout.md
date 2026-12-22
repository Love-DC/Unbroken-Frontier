# First-entry guide viewport layout

Baseline: `1dafbb8d9e6eb79b6df109493137117f5cfc546f` (private #1036 integration candidate).

## Scope and problem
The centered first-entry guide disabled word wrapping. At 900×600, the English mining step grew the panel to 894 pixels starting at x=150, so it extended beyond the viewport. Keep the existing guide, actions and control settings; apply the existing help-panel viewport-bound sizing pattern and allow word smart-wrap. No world, save, input, scheduler or domain-rule changes.

File allowlist: `godot/scripts/ui/player_hud.gd`, `godot/scripts/dev/test_guide_panel_width.gd`, this note. No changes to the parent integration branch. Roll back by reverting this single commit.

## Verification
Godot 4.7.2 official Linux headless, isolated project: after re-importing translation resources, guide steps 2–5 for both English and Simplified Chinese at 900×600 and 1280×720 fit the viewport and the panel encloses its body (16/16). Chinese translated header is asserted. The original overflow was reproduced in English. Actual native window, font appearance, touch interaction and public CI were not executed. The parent candidate's five food profile local checks are not evidence of this UI change's runtime test.
