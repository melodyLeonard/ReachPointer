<img src="Artwork/AppIcon.png" width="104" alt="">

# Reach Pointer

Control the macOS pointer with your eyes, your hand or both. Look toward a target to cover a large distance, then use a small palm movement to line up a click. Practice mode lets you try gestures without moving the system pointer.

## Build and run

Use macOS 14 or later, Xcode and a webcam. The repository includes the two Core ML models used by the app.

```sh
./build.sh
open "Reach Pointer.app"
```

1. Choose **Start camera** and grant Camera access. Check that your eyes, wrist and fingertips are visible. A second camera for your hand is optional.
2. Start with **Hand only** and try **Practice clicks & drag**. Keep a trackpad nearby.
3. For eye tracking, pause control and choose **Calibrate gaze**. Look at each of the nine targets, then complete five validation points. Check the error against the size of the controls you want to use.
4. Choose **Gaze + hand** or **Gaze only**. Grant Accessibility access before enabling desktop control. Press **Esc** to pause or **Stop camera** to end capture.

## Gestures

| Action | How to do it |
| --- | --- |
| Aim with gaze | Look at the target. In Gaze only, the pointer follows your eyes continuously. |
| Refine a gaze target | In Gaze + hand, look first, then raise an open palm and move it parallel to the display. Lower your hand for about a second to aim again. |
| Steer without gaze | In Hand only, move an open palm. Lower and reposition it for another stroke. |
| Left-click | Touch thumb and index for about a quarter second, then separate them. |
| Drag and drop | Hold the thumb–index pinch for half a second. Move while holding, then release to drop. |
| Right-click | Extend your index finger, briefly pinch thumb and middle finger and release. |
| Scroll vertically | Press **Control–Option–S**, move your hand up or down, then press the shortcut again. Scrolling suspends clicks. |
| Reset | Spread your fingers between gestures. Losing hand tracking during a drag releases the button. |

Even in Gaze only, clicks use pinches. If small targets are hard to hit, try **Steady gaze** and **Correct a point** before recalibrating. Changes in posture, lighting or camera placement can affect accuracy.

## Privacy and tests

Camera frames are processed locally. Calibration, corrections and optional passive learning use numerical samples saved on the Mac. The app does not save camera video.

Run `./test.sh` for gesture, calibration, practice and model checks. See the [calibration and testing notes](docs/calibration.md) for display-specific measurements, replay tools and model conversion.

## Model credits

The [GazeTR adaptation](GazeTR-NOTICE) is distributed under CC BY-NC-SA 4.0 for noncommercial use. The converted MediaPipe iris model is covered by the [MediaPipe license](MediaPipe-LICENSE).
