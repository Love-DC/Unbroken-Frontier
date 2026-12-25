# A cabinet built from its author's material

`garden.cabinet_bill.json` is an opt-in game data example. Its two cabinets have the same familiar wood-storage template, footprint, work time and visual. The first keeps the original log construction cost. The second instead requires one **Joinery kit**, a registered non-food intermediate actually made by **Pack kit** from a wood peg.

A `wood_storage` variant may omit `materials` (exact original building bill), or specify one mapping entry whose key is a registered, non-food `game.*` ID and whose value is an integer 1–60. There is no empty/free bill, partial override, arbitrary template or stock policy in this field. The selected world must provide that ID; explicitly declare a dependency if another module defines it. The same builder, visibility, delivery and save checks apply. The existing `accepts` field still independently decides what the complete cabinet stores.
