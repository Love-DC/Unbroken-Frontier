# Dedicated material cabinet

`garden.joinery.json` is an opt-in example. Cut one ordinary log into a wood peg, store it using the Peg cabinet's existing logistics, then run Pack kit to turn a peg into a joinery kit. A wooden workshop is the existing recipe template; the cabinet uses the existing wood storage footprint/construction.

A custom `wood_storage` variant can explicitly list one or two accepted items. Use `wood.log`, `wood.plank`, or a registered non-food item. The acceptance list is the complete filter, not an addition to every storage room. Registered foods still use the food system. Duplicate/unknown IDs and food in a material cabinet are refused. The module needs to include or explicitly depend on the item definitions. Base cupboards, ground zones and blueprint material bills are unchanged. This is a game-owned authoring rule, not a statement about launcher packaging.
