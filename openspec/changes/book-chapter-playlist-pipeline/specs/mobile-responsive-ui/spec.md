# Spec Delta: mobile-responsive-ui

## MODIFIED Requirements

### Requirement: Mobile Mini Player Bar
The system SHALL render a compact Mini Player bar (~64px height) docked at the bottom of the viewport on mobile screens (< 768px width), displaying a thin top-edge progress line, truncated chapter and chunk information, and touch-friendly controls (rewind 15s, play/pause, fast-forward 30s, and speed chip) without vertical character wrapping.

#### Scenario: Rendering compact player on mobile viewports
- **WHEN** the application is displayed on a mobile viewport (< 768px width)
- **THEN** the system displays the compact Mini Player bar pinned above the bottom safe area
- **AND** formats chapter title and chunk indicator on a single horizontal line without character squishing

#### Scenario: Primary touch playback controls
- **WHEN** the user taps Rewind 15s, Play/Pause, Fast-Forward 30s, or the Speed chip on the Mini Player
- **THEN** the system executes the corresponding playback action immediately with active visual touch feedback
- **AND** relative seeking resolves to the start of the containing target chunk

### Requirement: Expandable Full Player Bottom Sheet
The system SHALL present an expandable modal bottom sheet when the user taps the Mini Player info area, displaying an enlarged chapter title, high-resolution scrubber slider, chapter navigation controls (`|<`, `>|`), playback speed selector, volume slider, and auto-next toggle.

#### Scenario: Expanding full player sheet from mini player
- **WHEN** the user taps on the Mini Player bar body
- **THEN** the system slides up the Full Player modal bottom sheet with drag handle and backdrop dimming

#### Scenario: Controlling playback and scrubbing within full sheet
- **WHEN** the user drags the scrubber slider or taps chapter skip buttons inside the Full Player sheet
- **THEN** the system updates playback position or navigates chapters in sync with the audio player and reader

#### Scenario: Audiobook relative seeking controls in full sheet
- **WHEN** the user taps the rewind control in the Full Player sheet
- **THEN** the system rewinds by 15 seconds, resolved to the start of the containing target chunk
- **AND** when the user taps the fast-forward control, the system advances by 30 seconds, resolved to the start of the containing target chunk
