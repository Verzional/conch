# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.0] - 2026-12-12

### Added

- **ui:** add workspace and tab reordering and inline tab renaming
- **config:** materialize default presets in global config on startup
- **persistence:** add SQLite session store, global presets, and conch spawn

### Fixed

- **tabs:** disable window move while hovering or dragging tab pills
- **tabs:** prevent window drag when reordering tabs horizontally
- **ui:** restore live workspace drag feedback and unblock horizontal tab reordering
- **ui:** use direct-manipulation reorder, sync renamed tab icons with presets, and align tab labels
- **terminal:** reload presets on spawn and keep preset shells alive on exit
