# Spec Delta: desktop-playback-shortcuts

## MODIFIED Requirements

### Requirement: Desktop Keyboard Playback Controls
The system SHALL bind keyboard shortcuts for toggling play/pause, relative timeline seeking, chapter navigation, and volume adjustments when an EPUB book is loaded.

#### Scenario: Spacebar toggles playback
- **WHEN** the user presses the Spacebar key and no form input or modal dialog has active focus
- **THEN** the system toggles playback between play and pause without scrolling the page container

#### Scenario: Arrow keys seek audio timeline
- **WHEN** the user presses ArrowLeft or ArrowRight while not focused on a text input or interactive range slider
- **THEN** the system seeks audio playback backward by 15 seconds or forward by 30 seconds respectively, resolved to the containing chunk boundary

#### Scenario: Modifier arrow keys navigate chapters
- **WHEN** the user presses Control+ArrowLeft (or Meta+ArrowLeft on macOS) or Control+ArrowRight (or Meta+ArrowRight on macOS) while not focused on a form input
- **THEN** the system navigates to the previous or next chapter respectively

#### Scenario: Volume adjustment via arrow keys
- **WHEN** the user presses ArrowUp or ArrowDown while not focused on a form input
- **THEN** the system increments or decrements the audio player volume by 5% within the valid range of 0.0 to 1.0

#### Scenario: Mute shortcut toggle
- **WHEN** the user presses the 'M' or 'm' key while not focused on a form input
- **THEN** the system toggles mute state on the active audio player

#### Scenario: Chapter navigation shortcuts
- **WHEN** the user presses Control+ArrowLeft/Control+ArrowRight (Meta+Arrow on macOS) while not focused on a form input
- **THEN** the system navigates to the previous or next chapter respectively
- **AND** the '[' and ']' keys never navigate chapters in this binding set

#### Scenario: Playback speed shortcuts
- **WHEN** the user presses the '[' or ']' key while not focused on a form input
- **THEN** the system decreases or increases the playback speed respectively
