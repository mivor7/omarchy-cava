# Media & visualizer

A top-bar audio visualizer and media control for the Omarchy shell. It shows a small equalizer while something is playing, and opens a compact player popup.

The bar item is hidden when nothing is playing and the popup is closed.

## Install

```sh
omarchy plugin add https://github.com/mivor7/omarchy-cava.git --enable
```

## Remove

```sh
omarchy plugin remove io.github.mivor7.cava
```

Removal deletes the installed plugin directory. It does not change your theme, bar layout for other widgets, or music player.

## Usage

- Left click opens and closes the player popup.
- Right click plays or pauses.
- Middle click skips to the next track.
- Scroll moves to the previous or next track.

Track title, art, and transport controls come from an MPRIS player. The equalizer follows the default PipeWire source.

## Dependencies

- `cava`, using the `cava.conf` shipped in this plugin
- PipeWire
- An MPRIS media player, for track controls

## License

MIT. See [LICENSE](LICENSE).
