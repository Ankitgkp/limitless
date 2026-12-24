# Trackpad Probe

A native menu bar utility for Apple silicon Macs on macOS 26 or later. Enable controls, then hold Right Command to use the active layout. The first layout uses the left edge for brightness, the right edge for volume and the top row for playback. The optional bottom slider runs horizontally. The top 12 mm spans both upper corners. Side sliders start below the button row and extend to the bottom corners. With the top buttons off, they use the full height.

## Customize the pad

- Choose **Add app** to create an override for an application. The frontmost app selects the layout when you press the trigger. Apps without an override use Default. Presets replace the selected layout. Export a JSON copy first to keep an earlier configuration.
- Click a slider for edge actions, custom increase/decrease pairs and sensitivity. Each slider uses the previous 3 mm activation threshold and 1 mm update minimum. The default gain is 50 points per full swipe. The overlay shows a relative control value. Discrete actions fire at 6.25-point intervals, with finer steps for scrolling.
- Click a top button to assign up to eight taps. Widths are proportional for rows of up to three. Choose Keyboard shortcut, click the recorder and press the combination. Shortcut mappings depend on the target app, keyboard layout and system settings.
- Use **Drawings** to add a shape and choose its action. Click Train, hold the trigger and draw three single strokes, lifting between them. Keep the starting point and direction consistent. Training saves normalized templates locally. After training, release and hold the trigger again to use the layout.
- Click the gear to select one or more keys, enable optional haptics and choose the overlay. A full pad appears on key-down. Compact feedback appears on contact. The last slider value stays visible until release. Closing the settings window leaves the menu bar utility running.

## Build and run

Install Xcode 26 or compatible Apple Command Line Tools, then run:

```sh
./scripts/build-app.sh
open ".build/Trackpad Probe.app"
```

The script builds and ad hoc signs the local app by default. It uses SwiftPM with local build caches and has no package dependencies.

Run `./scripts/test.sh` to check the slider recognizer with simulated touch frames.

In the setup window choose **Enable**. If access is missing, choose **Open Settings** and grant the indicated permission. **Show app** reveals the running build in Finder so you can drag it into the list. The app retries automatically when access is available. **Cancel** stops waiting. If an ad hoc rebuild leaves an outdated permission entry, remove that entry and add the current build. For consistent signing across builds, set `TRACKPAD_SIGNING_IDENTITY` to the same Apple Development or Developer ID Application identity before building. Use **Disable controls** or **Quit Trackpad Probe** to stop. **Refresh Trackpads** retries detection after connecting an external trackpad.

## Package and release

`./scripts/package-app.sh` builds the app and writes a zip and its SHA-256 checksum to `.build/dist`. GitHub runs it for every push and pull request and keeps the zip with the run for 14 days.

To prepare a release, set `CFBundleShortVersionString` in `scripts/Info.plist`, merge that change, then tag it with the same version:

```sh
git tag v0.1.0
git push origin v0.1.0
```

GitHub builds the tag and creates a draft release. Nothing is public until you publish the draft.

These builds are ad hoc signed and not notarized, so macOS blocks a downloaded copy the first time it opens. To allow it, try to open the app, then go to **System Settings > Privacy & Security** and choose **Open Anyway**. Each new version may also need its Accessibility permission granted again.

## Feasibility checks

Run these checks with the built-in trackpad and again with each Magic Trackpad model and connection type you plan to support:

1. In a foreground app, move the pointer and tap or click without holding a modifier. Repeat while holding Left Command, then try the same center input with Right Command held. Compare modified clicks with normal macOS behavior for the same modifier.
2. Hold Right Command and start a new touch within 12 mm of the trackpad’s right edge. Check that the pointer stays still during the first 3 mm and throughout the slide. Slide up and down and verify that the value changes and the foreground app keeps focus. Release Right Command mid-slide and verify normal pointer motion resumes immediately.
3. Lift your finger or add a second finger while holding Right Command. The last value should stay visible while normal pointer movement and native gestures resume. Check scroll, pinch and desktop swipes. Release Right Command to dismiss the overlay. Simultaneous external mouse movement may also be suppressed during capture.
4. Try Bluetooth disconnect and reconnect, sleep and wake, and switching away from and back to the login session. If the input filter is disabled by macOS, check that native input returns and the menu offers manual reactivation.
5. Save your work first, then turn off Accessibility for the app in System Settings while the slider is enabled. Check that input keeps working and the menu reports the change within about a second.
6. Sample idle CPU, wakeups, and memory with the slider enabled. Measure latency and any cursor drift on a physical slide before expanding support. A successful build or stream probe cannot establish those behaviors.

Read the sensor dimensions and run a device stream smoke check without creating an event tap:

```sh
".build/Trackpad Probe.app/Contents/MacOS/TrackpadProbe" --probe
```

The touch bridge loads Apple's private framework at runtime. The callback layout and lifecycle follow the published [MultitouchSupport ABI reference](https://github.com/lauschue/Remotastic/blob/main/MultitouchSupport.h). The recognizer verifies trackpad coordinates before using them and stops suppressing motion if touch frames go stale.
# limitless
