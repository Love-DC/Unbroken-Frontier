# Attribution

Unbroken Frontier reuses the following third-party Godot components. Their source
and license files are retained alongside each component.

## Game framework and presentation

- **Maaack's Godot Game Template** — reusable main-menu, options, pause-window,
  credits, theme, and editor framework. Source: https://github.com/Maaack/Godot-Game-Template
- **Maaack's Scene Loader** — asynchronous scene loading and loading-screen
  support. Source: https://github.com/Maaack/Godot-Scene-Loader
- **Maaack's Music Controller** — persistent music playback and transitions.
  Source: https://github.com/Maaack/Godot-Music-Controller
- **Maaack's UI Sound Controller** — shared UI interaction audio.
  Source: https://github.com/Maaack/Godot-UI-Sound-Controller

## Reusable plugins

- **Beehave** — behavior-tree framework.
- **Dialogue Manager** — dialogue authoring and runtime framework.
- **Phantom Camera** — camera tooling and camera behavior framework.
- **GLoot** — inventory and item data framework (retained in the repository;
  not enabled in the editor by default).
- **Plugin Updater** and **Clean Copy Examples** — editor utilities.

Each component's original license and attribution are retained in its respective
`addons/<component>/` directory. Plugin code is preserved even when a feature is
not yet connected to current gameplay.

## Engine and ECS

- **Godot Engine** — MIT License. https://godotengine.org/
- **VortarisECS** (`addons/vortarisecs/`) — author ASDF Studio; see
  `addons/vortarisecs/LICENSE` and `plugin.cfg`. Used by the project's
  `VECS` backend.

The project-specific main menu and pause menu use the retained template
framework; the main-menu entry routes to `scenes/game/colony_world.tscn`.
Template branding, the opening logo sequence, platformer demo levels, tutorial,
and demo win/loss flow are not part of the game.
