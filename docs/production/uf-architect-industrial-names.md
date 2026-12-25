# Architect industrial building labels

Base `b6cb3e9275ef910426cb6b20cf237ea05bfdfcb9` (#1039). The actual menu rows and HUD displayed `iron_smelter`, `mineral_depot`, and `reinforced_storehouse` instead of their existing localized name. Menu-specific legacy labels take priority, but its fallback bypassed the existing `PlayerText.building_name` projection. Reuse that projection, which also already honors custom workshop names and keeps unknown identifiers visible. Preserve existing name overrides: deleting the entire table would regress thatch roof. No additional name table, translation entry, domain rule, inventory scan, or controller changes.

Allowlist `godot/scripts/world/architect_menu.gd`, `godot/scripts/dev/test_architect_industrial_names.gd`, this note. Revert the commit to return to previous names.

Godot 4.7.2 Linux headless calls actual `ArchitectMenu.entries` and HUD's `_architect_row_label`, both English and Simplified Chinese. Original 4/10 (six target name failures), candidate10/10 including thatch roof and visible unknown identifier; costs retained. Independent agent in-memory A/B verified the target 0/6→6/6, other 24 types × 2 languages 48/48 unchanged. No native real window, Windows or public CI claimed for this change.
The candidate also executed building-research full local mode: 259/259, unchanged from the parent fixture correction. Only the two intentional negative fixture diagnostics occurred. The other two industrial profile checks are parent results, not a fresh public CI run.
