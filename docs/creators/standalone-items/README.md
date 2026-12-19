# DATA-only pantry item example

Install `garden.honeycake.json` in the game's `user://mods` folder and explicitly opt it in for a new colony. This module has no plant or animal. Its finished item uses the content ID `game.honeycake`, display name Honeycake, and 32 nourishment. At a ready wood cookstove choose **Bake cake** to process one ordinary berry into one Honeycake.

The optional `items` array accepts objects with `id`, `name`, and optional numeric `nutrition` from 1 to 100. A standalone ID must be a new `game.*` ID. Do not redeclare core items, crop IDs, animal drops, or another selected module’s item. Failed selections do not modify the live world. Item names are single line, at most 48 characters. An item without nutrition is not edible. Edible registered items use the existing food-bin acceptance rules; there is no storage, code, or asset field. A separate enabled module can refer to the item from its recipe and should declare the defining module and version in `requires`.

The standalone declaration is useful for recipe outputs or other existing systems that reference item IDs. It does not create a spawn source by itself. The game interprets item and recipe declarations; a launcher preflight is not proof that a game supports them.
