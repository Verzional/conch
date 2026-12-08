# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **terminal:** wire multi-line input bar, heredoc continuation, and upward autocomplete
- **autocomplete:** add off-main-actor completion engine, popover, and curated specs
- **terminal:** add docked native bottom input bar with raw PTY handoff
- **terminal:** add zero-config zsh integration and bottom-anchored command headers
- **terminal:** add per-block hover copy toolbar and OSC 133 block extraction
- **links:** add Cmd+Click URL and file path resolver with hover underlines
- **tabs:** add fluid tab transitions and sliding active highlight
- **terminal:** route host shortcuts past Ghostty and wire Phase 1 app commands
- **settings:** add native macOS settings window for appearance and environment
- **workspaces:** add centered workspace quick switcher overlay
- **tabs:** add shrinking tab bar with right-aligned hints and diff pill
- **config:** add global config and workspace tab recipe parser
- **ui:** add animated WorkspaceSidebar with full-screen aware toggle
- **terminal:** add persistent multi-workspace TerminalHostView and hidden titlebar
- **models:** add @Observable Workspace, TerminalTab, and AppState

### Changed

- **structure:** adopt VSA layout and extract IconButton component

### Fixed

- **ui:** restore sidebar collapse slide animation and prevent right-edge tab clipping
- **terminal:** add per-tab boot veil, opaque backing layer, and input bar lifecycle
- **terminal:** align bottom-anchored block extraction and unfocused hover interaction
- **terminal:** eliminate new-tab surface initialization flicker
- **shortcuts:** move workspace switching to Cmd+Option+1-9
- **window:** restore native titlebar fill and drag behavior
