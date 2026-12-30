# Run Metronome for iPhone

A native version of the run interval metronome. Set a cadence, minutes on and minutes off.
The beat keeps playing with the screen locked or another app open, and it plays on top of
music from other apps instead of pausing it.

## Build and install

You need a Mac with Xcode 15 or later and your iPhone (iOS 16 or later).

1. Open `ios/RunMetronome.xcodeproj` in Xcode.
2. Select the RunMetronome target, open Signing & Capabilities, and choose your Team
   (a free Apple ID works). If Xcode reports the bundle identifier is taken, change it.
3. Plug in your iPhone, pick it as the run destination, and press Run.
4. On the phone, the first launch may ask you to trust the developer in
   Settings > General > VPN & Device Management.

With a free Apple ID the app stops opening after 7 days until you press Run again.
A paid Apple Developer account removes that limit and allows TestFlight.

## How the sound works

`MetronomeEngine.swift` uses an audio session with the `playback` category and the
`mixWithOthers` option, plus the `audio` background mode in `Info.plist`. One run/rest
cycle is queued as a chain of small buffers on an `AVAudioPlayerNode`, so beat timing comes
from the audio clock.
