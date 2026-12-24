# Trackpad Probe

A native menu bar prototype for Apple silicon Macs on macOS 26 or later. Hold Right Command, put one finger on the right edge of the trackpad, and slide vertically. The preview starts at 50 and keeps its value between swipes. A full-height stroke changes it by 50 points by default. Choose 25, 50, 75 or 100 points in Slider Settings. This relative mapping follows the approach in [SlideSense](https://github.com/shashvat1965/slidesense/blob/main/Sources/SlideSenseCore/Model/SlideEngine.swift). A slide captures after 3 mm of vertical travel. The preview ignores changes smaller than 1 mm after each update.

## Build and run

Install Xcode 26 or compatible Apple Command Line Tools, then run:

```sh
./scripts/build-app.sh
open ".build/Trackpad Probe.app"
```

The script builds and ad hoc signs the local app by default. It uses SwiftPM with local build caches and has no package dependencies.

Run `./scripts/test.sh` to check the slider recognizer with simulated touch frames.

In the setup window choose **Enable Right Command Slider**. Follow the macOS prompt to allow Accessibility, then choose **Enable Right Command Slider** again. If the app asks for Input Monitoring, grant it and relaunch if macOS requests a restart. Use **Disable Slider** or **Quit Trackpad Probe** to stop. **Refresh Trackpads** retries detection after connecting an external trackpad.

## Feasibility checks

Run these checks with the built-in trackpad and again with each Magic Trackpad model and connection type you plan to support:

1. In a foreground app, move the pointer and tap or click without holding a modifier. Repeat while holding Left Command, then try the same center input with Right Command held. Compare modified clicks with normal macOS behavior for the same modifier.
2. Hold Right Command and start a new touch within 12 mm of the trackpad’s right edge. Check that the pointer stays still during the first 3 mm in **Ready** and throughout **Sliding**. Slide up and down and verify that the value changes and the foreground app keeps focus. Release Right Command mid-slide and verify normal pointer motion resumes immediately.
3. Lift your finger or add a second finger while holding Right Command. The last value should stay visible in Ready mode while normal pointer movement and native gestures resume. Check scroll, pinch and desktop swipes. Release Right Command to dismiss the overlay. Simultaneous external mouse movement may also be suppressed during capture.
4. Try Bluetooth disconnect and reconnect, sleep and wake, and switching away from and back to the login session. If the input filter is disabled by macOS, check that native input returns and the menu offers manual reactivation.
5. Save your work first, then turn off Accessibility for the app in System Settings while the slider is enabled. Check that input keeps working and the menu reports the change within about a second.
6. Sample idle CPU, wakeups, and memory with the slider enabled. Measure latency and any cursor drift on a physical slide before expanding support. A successful build or stream probe cannot establish those behaviors.

Read the sensor dimensions and run a device stream smoke check without creating an event tap:

```sh
".build/Trackpad Probe.app/Contents/MacOS/TrackpadProbe" --probe
```

The touch bridge loads Apple's private framework at runtime. The callback layout and lifecycle follow the published [MultitouchSupport ABI reference](https://github.com/lauschue/Remotastic/blob/main/MultitouchSupport.h). The recognizer verifies trackpad coordinates before using them and stops suppressing motion if touch frames go stale.
# limitless
