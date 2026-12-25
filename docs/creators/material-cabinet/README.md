# Dedicated material cabinet

`garden.joinery.json` is an opt-in example. Cut one ordinary log into a wood peg, store it using the Peg cabinet's existing logistics, then run Pack kit to turn a peg into a joinery kit. A wooden workshop is the existing recipe template; the cabinet uses the existing wood storage footprint/construction.

A custom `wood_storage` variant can explicitly list one or two accepted items. Use `wood.log`, `wood.plank`, or a registered non-food item. The acceptance list is the complete filter, not an addition to every storage room. Registered foods still use the food system. Duplicate/unknown IDs and food in a material cabinet are refused. The module needs to include or explicitly depend on the item definitions. Base cupboards and ground zones are unchanged.

A variant can optionally set a `materials` object with exactly one nonfood item and an integer amount from 1 to 60, for example `"materials": {"plant.material": 4}`. A nonfood crop identified in this module, or in a module named with an explicit `requires` entry, can also supply a bill. A food, unknown item or undeclared external item cannot supply a bill. This construction cost does not expand what the finished cabinet accepts. The standard wood-cupboard blueprint still uses logs. This is a game-owned authoring rule, not a statement about launcher packaging.
