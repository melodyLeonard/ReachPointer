## Steady gaze and point correction

For the combined C922 and LG setup, the current seat reference and corrections load on Start camera. Existing users do not need to run calibration again. Desktop pointer control is separate from practice and requires Accessibility permission.

- **Steady gaze · 9 s** measures the natural motion of your eyes at a central target. Blink normally. The camera processes the frames in memory. The app saves numerical gaze and eyelid measurements, an optional seat reference from median facial features, tuning settings and corrections in local preferences. A new seat reference can replace earlier corrections. Use this only after moving your camera or seat substantially.
- **Correct a point** lets you click anywhere on the display using a trackpad. Look at the white dot while the ring fills. Orange shows the frozen estimate. Click or drag the mint dot to the intended location, or choose Use white target. Save correction applies it locally. Undo correction removes the newest point. Up to 24 points are retained per profile. Recalibrating or running Check both resets that profile’s stability tuning and point corrections.
- **Practice clicks & drag** uses the same gaze smoothing as live desktop mode. The display timer requests updates at 60 Hz. The camera runs more slowly. A hold radius helps stabilize fixation but can suppress small intentional movements. For small controls, use Gaze + hand and finish by moving your palm.

Run `./test.sh` to replay the stored C922 fixation if present, simulate blinks and gaze changes at 3440 × 1440, and test correction placement, saving and undo. FocusBench.swift measures radial variation around a fixation separately from target accuracy. It uses 60 phase shifts of the recorded noise around simulated targets. These trials do not substitute for live testing across the screen. They do not verify physical click latency. Simulated blinks close for roughly 0.2 seconds. Frame rejections during a live session can also result from missing landmarks or predictions outside the model range.

## First session

1. Keep your trackpad available. Use the preview from your actual seat. Aim the camera close to screen center, with light on your face and space for one hand. If your eyes are unclear, move the external camera closer to your seat. Compare both cameras before settling on a setup.
2. Start in Hand only. Allow Accessibility in System Settings → Privacy & Security for system pointer events. If macOS requires reopening the app, do that before testing. Show an open palm, select Enable control and practice over an empty desktop. Press Esc to pause. Stop camera to end capture.
3. Move your palm parallel to the screen. Lower your hand to reposition. Spread your fingers briefly between gestures. Pinch index and thumb for roughly a quarter second and release to click. Hold for half a second to drag, then release to drop. Pinch middle finger and thumb with index extended for right click. Control + Option + S toggles vertical scrolling, which disables clicks while active.
4. Pause and select Calibrate gaze. Follow nine dots and five verification dots, keeping your head steady. Each takes about two seconds. Gaps longer than 350 ms restart the target. Cancel with Esc. The mint ring in preview represents a screen position. Compare median and worst errors in screen points with the size of your usual targets. A saved calibration can still be too inaccurate for small controls. Failed calibration leaves the prior profile intact.
5. Choose Gaze + hand. Look at the target before bringing your open hand into view, then steer with your palm. Lower your hand for a second to aim again. Gaze only moves continuously and still uses hand pinches for clicking.

## Limitations

Apparent palm size scales movement and face width gates gaze. These are proxies for distance, not measurements in meters. Try to keep your palm facing the camera. Recalibrate after moving your seat, display or camera. Low light, glasses, head motion and occlusion can cause errors. Losing the hand during a drag releases the button. Test on harmless targets before relying on gestures. Accuracy varies. There is no dedicated double-click gesture.

## Development

Requires macOS 14+ and Xcode command line tools. Quit the app before rebuilding with `./build.sh`. The build is ad hoc signed, so macOS may require granting permissions again after rebuilding. Run synthetic checks with `swiftc Core.swift Tests.swift -o /tmp/reach-checks && /tmp/reach-checks`. These do not measure live tracking quality.

## Extended desktop and practice

Choose Gaze display before calibration. Gaze targets one display at a time. Hand movement crosses adjacent displays. Calibration is scoped to the gaze camera, display ID and logical size. Switching layouts pauses control. The app reports usable detections over three seconds of processed frames. Processing time covers the primary camera callback through main-thread delivery, excluding exposure, capture queue and display latency.

Practice clicks & drag runs with system control paused. Gaze only follows your eyes continuously, except while committing a click. The dot disappears if tracking is lost. Gaze + hand follows gaze until an open palm takes over. Lower your hand for a second to aim again. Hand only ignores gaze. Pinch and release inside each ring. Then grab the blue window with a sustained pinch, drag its center to the ring and release. The session replays four successful paths at the current sensitivity and ±6%. It keeps a change only if mean replay error improves by more than three points. The result is a prediction on the same paths. Repeat to verify on fresh movements. Hand traces stay in memory and are cleared when practice ends. Esc exits.

## LG and C922 test notes

The LG profile measured 98 pt median and 204 pt worst gaze error on five validation targets. Use gaze for rough placement. In preview the C922 delivered around 24 processed frames per second. The new ultrawide default is 0.40. The motion filter uses three palm samples and a 2.4% palm-size dead zone. The median filter can add about one frame of lag. The pointer pauses while fingertips close. The initial drag trial was incomplete.

Run `swiftc Core.swift MotionBench.swift -o /tmp/reachbench && /tmp/reachbench` to reproduce the synthetic jitter and travel benchmark. It uses a 200-pixel palm, a 3440-point display, periodic jitter and an isolated 37-pixel error, then 100 pixels of intended travel. No camera images are needed. The original filter at 0.55 had 251 points peak drift and 814 points of travel after 20 frames in this scenario. The updated filter at 0.40 measured 2 points peak drift and 402 points of travel. This measures the response to the specified artificial input only.

## Gaze correction

Correct gaze offset uses five targets for scale and offset and five more to compare the current and proposed models. It saves only if median error improves by more than three points without a worse maximum. The panel shows the saved model’s original validation figures. The status line shows the latest comparison. During the LG retest, median error increased from 120 to 150 pt and worst error decreased from 288 to 213 pt, so the original model stayed in use. The comparison measures steady fixation, not continuous cursor accuracy.

Run `./test.sh` to check continuous gaze, correction rejection, gestures, motion filtering and practice.

## Iris + head

The app runs the MediaPipe iris landmark network locally on two roll-aligned 64 × 64 eye crops. Vision locates the face, eye regions and nose. The dedicated model refines the eye corners and estimates each iris center. The screen mapping also uses the nose position relative to the eyes, the midpoint of the eyes in the frame, their separation and roll. These are relative pose and distance cues. The mapping is specific to the camera, display and screen resolution.

Use Calibrate iris once at your normal seat. The app compares five regularization strengths by leaving out each of the nine training dots in turn. Five further fixations score the chosen model. A positive horizontal bias means the estimate falls right of the target. The horizontal stepper moves the estimate in 0.5 cm steps using the display size reported by macOS. Negative moves left. Reset clears the manual adjustment. A newly saved fit clears it too. Each tracker starts with zero adjustment unless a manual value was saved. Displayed calibration statistics precede any manual trim. Eye visibility measures usable detections, not accuracy.

Model source https://storage.googleapis.com/mediapipe-assets/iris_landmark.tflite (MediaPipe, see MediaPipe-LICENSE). Iris.mlmodel is a converted Core ML version. To reproduce with Python 3.9, install coremltools 9.0, numpy 1.26.4 and tflite 2.18.0 in a virtual environment. Run `python verify_iris.py /path/to/iris_landmark.tflite` to regenerate and check both outputs against a NumPy evaluation. Building the app uses the bundled model and Xcode. Python is unnecessary at runtime.

## Combined tracker

Combined uses both saved profiles for one camera and display. It starts in gaze-only preview. The combined tracker requires both predictions. Missing or closed-eye frames hold the last valid gaze briefly. Tracking loss longer than 450 ms clears the estimate. Relative distance compares calibration face width to the current face width. Eye midpoint uses the unmirrored camera frame. Turning the head can change apparent face width.

The initial weighting includes prior median errors and model sensitivity to simulated feature noise. Check both uses the same frames for both models, with five fixations for tuning and five other targets for comparison. The app excludes the first 650 ms of each target and takes median coordinates from at least eight simultaneous predictions. It tries seven weights independently for each axis and fits bounded scale and offset, leaving out each fitting target in turn. It keeps the candidate only if its median error on the comparison targets improves by more than two points and its worst error does not increase. The comparison scores describe steady fixations. They do not measure desktop click success.

The comparison saves the ten paired screen estimates, targets, face widths, model snapshots, mix and summary locally in preferences for replay. It does not save photos or video. A fresh comparison replaces the last one. Any change to the source models invalidates the mix. The combined horizontal trim is separate from either standalone trim.

For a local replay run `swiftc Core.swift BlendBench.swift -o /tmp/ReachBlendBench && /tmp/ReachBlendBench`. This uses saved LG profiles and synthetic inputs with added feature noise, a common gaze shift, and variation in face size. It also checks fallback and rejection of harmful shifts. Simulations cannot establish real accuracy.

## Test clicks across display

This timed test runs in Gaze only mode on the chosen display. It never activates desktop control or changes the calibration. Keep one palm visible, look at each mint ring, then briefly pinch thumb and index and release. Spread your fingers before the next pinch. The ring advances on the first recognized left click after 600 ms or after four seconds. Esc cancels. A hit means a click within 42 screen points. Unrecognized pinches and skipped targets appear as timeouts. The center, edges, corners and three short shifts are included. Targets never feed into the gaze estimator.

The most recent completed test is stored locally under the active camera/display/tracker profile. It includes target and click positions, pointer coordinates, elapsed times, gaze estimates and eyelid opening values. No camera images are stored. Run `swiftc Core.swift Stability.swift ClickReplay.swift -o /tmp/clickreplay && /tmp/clickreplay` for a numerical comparison. Replay uses the currently saved combined LG profile, and its final gaze position can differ from the position displayed at pinch onset.

For the small-shift simulation run `swiftc -O Core.swift Stability.swift PrecisionBench.swift -o /tmp/precision && /tmp/precision`. It adds the recorded C922 fixation noise to saved estimates and simulates an open palm and a pinch. It uses the same offset in raw and intended space and tests the mapping near known corrections, so it cannot establish accuracy at unseen targets. The original 110-point hold setting remains. At 3440 × 1440 with a 110-point hold, small shifts use two consistent ten-sample windows after a 28-frame warm-up. At 24 fps the windows span 0.83 seconds. Other configurations retain their prior filter. The display timer continues to smooth movement.

Quick pinch test uses three nearby rings, allowing six seconds per ring. It saves the two most recent completed short runs separately from the full sweep. Both tests include numerical thumb-to-index distance relative to the palm, with −1 for unavailable hand frames. Run the compiled ClickReplay tool with `--quick` to check the short test. A brief loss of fingertip data can now bridge up to 95 ms during pinch recognition. A missing middle fingertip no longer prevents a left click. The correction map extrapolates from its boundary before clipping the final output to the screen.

The twelve-ring gaze-only session recorded a median final pointer error of 170 points. No pinch was attempted in that run, so it cannot measure click accuracy. Prior simulator and calibration numbers use different inputs and do not predict the live hit rate.

Custom pinch uses a saved multiplier for the current camera, display and tracking profile. Uncheck it to revert to the standard thresholds without losing your saved value. Run `swiftc Core.swift Stability.swift PinchReplay.swift -o /tmp/pinReplay && /tmp/pinReplay` to compare both detectors on the latest quick test. Replay only models index pinches. It cannot verify right clicks or determine whether a gesture was intentional.

### Live C922 check on the 3440 × 1440 LG

The custom detector recorded three left clicks in three rings. The misses were approximately 220, 157 and 122 points, all outside the 42-point radius. The first two clicks landed at the same position despite an 80-point target shift. Subtracting the median horizontal and vertical error from those three clicks increased the earlier 12-target median from 170 to 215 points in offline testing. That offset was left out. The two runs used different builds, so this comparison only checks whether the offset transfers. Use Gaze + hand in preview to test manual fine positioning before turning on desktop control.

### Offline LG replay

Run `swiftc -O Core.swift Stability.swift Passive.swift ScreenBench.swift -o /tmp/lg-screen && /tmp/lg-screen --regional`. This reads local profiles without opening a camera or writing to preferences. The benchmark expects one combined LG sweep, two quick runs, a fixation recording and saved corrections. It reports median and 95th percentile errors in display points. The motion estimate is measured before display animation and pinch freeze.

- The full sweep and both short runs replay in chronological order within each run. The reported late position is the coordinate-wise median of the second half of each ring. The upper-left ring had no valid late estimate, so it uses the last available estimate from the first half.
- The regional simulation extracts deviations from each ring's median after two seconds, retaining the 11 locations with at least 32 valid observations. It cycles through those sequences across 24 saved estimates and ten directions. Omit `--regional` for center fixation noise or add `--stress` to include earlier observations from 1.25 seconds, including movement toward the first ring. This stress case can produce large jumps.
- The tuned filter averages eight initial observations, applies 65% of sustained small movements in noisy conditions, and permits smaller steps when 20 samples cluster tightly inside the display. Corrections influence a wider area while preserving manual anchor locations. This tuning applies to any profile using 3440 × 1440 and a 110-point hold.
- On the development recordings the 12-ring median late error fell from 154 to 137 points and median final error from about 170 to 162. Regional median relative error after 1.75 seconds fell from 74 to 45 points for an 80-point step. For 32 and 48 points it remained equal to the step size. For 140 points it rose from 79 to 82. Peak stationary drift at the 95th percentile fell from 96 to 68 points. The two short runs had median final errors of 134 and 160 points, previously 158 and 156. These are tuning results on reused samples. They do not establish live click accuracy.

### Fine movements below 48 points

The 3440 × 1440 profile at a 110-point hold now compares two 30-frame windows per axis after the normal movement checks. A noisy vertical estimate can coexist with a usable horizontal estimate. Each adjustment is limited to 28 points per axis and 40 points overall before correction mapping. A larger confirmed movement resets this offset. At 24 fps, two full windows take 2.5 seconds after startup or a history reset. With an established baseline, collecting 30 more samples takes 1.25 seconds. Short glances may be missed.

The expanded ScreenBench runs 240 simulations per step using 24 anchors and ten directions. The “closer by 20%” count measures relative displacement error below 80% of the requested step after 42 frames. A stationary estimate cannot pass this test. This measures partial progress, not a click hit. The step is injected into estimated coordinates and cannot establish how the camera responds to an actual eye movement.

Use `--regional --interior` to exclude recordings touching screen boundaries, `--quick-noise` for noise from the earlier three-ring run, or `--rotate` for different directions and noise phases. The long hold test cycles the recorded noise for ten seconds. It is a simulation, not ten seconds of independent observations.

On the regional replay the count rose from 2 to 26 at 24 points, 7 to 40 at 32, 31 to 71 at 40 and 55 to 93 at 47. The median relative errors were still 24, 32, 40 and 46. The gains were smaller excluding boundary recordings (37 to 50 at 40 points). Stationary trials with more than one point of travel stayed at 42/240 and the 95th percentile peak stayed at 68 points. Median errors for 80, 100, 140, 300 and 700 stayed unchanged in regional simulation. Full-sweep replay positions were unchanged. The saved numerical gaze traces do not include the images needed to evaluate a different image-based gaze model.

## Passive learning on the C922 and LG

Start the camera with the C922, LG HDR WQHD at 3440 × 1440, Combined and Passive learning selected. Keep Reach Pointer in Preview while using the physical mouse normally. No dot pass is required. If macOS asks for Camera access, allow Reach Pointer. Desktop control remains separate. The saved Vision, iris, seat and correction profiles stay in use.

- **Collecting** uses the cursor approach to qualify a left click. It normally requires at least 14 points of recent motion and four recent steady readings. Short approaches have a separate distance check described below. It discards drags over six points, long presses, other screens, stale frames and blinks. It skips the Reach Pointer window, practice and desktop control. It may skip fast clicks. A baseline more than 520 points away is dropped from validation and the click is treated as a reference only. Clicks are imperfect labels because attention can move before a press.
- **Reference only** means the combined model cannot currently produce a reliable screen point. Stable GazeTR and iris measurements can still be paired with an ordinary click. These examples can train a candidate but cannot count as validation. When the combined model is unavailable, the pointer stays paused. Up to 12 additional references wait for the next fit, leaving existing validation checks intact.
- **Checking** starts after at least 24 examples covering six of twelve screen regions. The absolute regression uses GazeTR outputs. A second ridge regression learns paired differences in GazeTR and iris features and estimates position relative to nearby accepted references. It is a custom differential estimator. The GazeTR network weights stay frozen. The model uses a roll- and scale-aligned Vision face crop as an approximation to normalized face input.
- **Validated** requires at least 12 later checks covering four regions, improved mean and median errors, no increase at the 90th percentile and preservation of hits within 42 points. When the check fails at 24 examples the app refits and starts a fresh check. Validation uses pre-click features and estimated targets, so it does not measure live pointing latency. While control is enabled, training pauses. Learned adjustments are capped at 32 points and held for each coarse fixation. The existing blink and fixation filters are still active.

Processing runs locally. The app saves up to 72 fitted examples, 12 pending references and 24 checking examples per profile in local preferences. Each includes numerical facial features, face width, baseline gaze and click coordinates. It does not save camera images, screen contents, mouse paths or application names. Turn off Passive learning to bypass the model. Forget learning clears its examples for the currently loaded profile while retaining manual corrections.

### Model files

The app bundles GazeTR.mlpackage converted from the authors’ ETH-XGaze checkpoint. See GazeTR-NOTICE for attribution and noncommercial terms. The normal build needs no Python or downloads. To reproduce the conversion put the upstream model.py, resnet.py and checkpoint (weights.pt) in a separate directory. Run `python convert_gazetr.py /path/to/directory` with Python 3.11, torch 2.7.1, coremltools 9, NumPy 1.26.4 and Pillow. The script checks input hashes and compares synthetic predictions with the PyTorch export. Run `./test.sh` for native inference, click selection, validation and stability tests.

For a read-only progress check, run `swiftc Core.swift Stability.swift Passive.swift PassiveReplay.swift -o /tmp/PassiveReplay && /tmp/PassiveReplay`. This reports aggregate counts and errors on the later withheld checks, without printing individual features or click positions.

### Learning short mouse approaches

In Preview with the camera running, the short click count uses the net distance from the most recent mouse rest to the press. A rest lasts at least 200 ms. The movement must be at least four and less than 48 screen points and the path must be no more than 2.5 times the displacement. The press itself can contribute the last step. Single-point increments accumulate. A prior accepted click is no longer required. The app keeps the earlier flags for legacy clicks. Repeats within 320 ms, drags, stale samples and unstable eyes remain excluded. The displayed counts describe retained examples.

The moves counter includes qualifying short moves followed by a pause of at least 450 ms with stable eye features at both ends. A subsequent click may also be counted separately. Only a numerical feature difference and a displacement are kept. Up to 48 moves are buffered, with a frozen snapshot for the candidate. They enter the next differential fit at reduced weight and never supply absolute screen positions or validation labels. Candidates trained with such moves require at least three short click checks among at least twelve validation clicks. Mean error on those short checks cannot increase. The current cursor filter is unchanged.

Hover over the learning status for aggregate event counts since this update. PassiveReplay also reports these counts. Reasons include insufficient recent motion, repeated presses, insufficient or unstable eye readings, loss before release and drags. These counters include only events observed by the preview sampler and exclude past activity. They are cleared with Forget learning. An example marked reference only can still count as a short click.

For repeatable sampling across the screen, use `--grid --regional` with ScreenBench. The grid has 24 locations independent of the number of manual corrections. Use `--clicks` for simulations around recorded pre-click gaze positions with valid baseline estimates. With `--regional --interior --grid`, the noise excludes recordings that touched the display boundary. Counts from the older 24-correction benchmark above are historical. The current profile has since changed. A future automatic seat replacement keeps one previous map and trace in local preferences under the previousSeat suffix.

### LG correction recovery

The older 24 estimated and intended coordinate pairs were reconstructed from a diagnostic listing rounded to whole display points. The original seat vectors were unavailable. The local archive under `~/Library/Application Support/Reach Pointer/Recovery/` contains the recovered data in `LG-24.json`, a readable `LG-24-points.csv` and the pre-recovery filter settings in `before-recovery.json`. Keep these files private. The recovered offsets are inactive because they increased errors on the newer sweep. The camera comparison and model fitting paths can still reset active corrections, so keep this archive separate from live preferences.

To compare the current setup with the old map using the same eyelid cutoff, compile ScreenBench as above and use `--grid --regional --recovery 1 110 --same-gate`. For no spatial corrections at a 58-point hold use `--grid --regional --recovery 0 58 --same-gate`. The benchmark is read-only. The first numeric value scales the recovered offsets and the second sets the simulated hold radius. The restored 110-point setting activates the small-movement detector. It reduced simulated stationary drift, but many sub-48-point movements still did not register.
Use `--pending-moves` with PassiveReplay to run an exploratory comparison of buffered relative moves against the current withheld clicks. This does not update the saved candidate or count as validation.

### Reviewing small movements across the LG

The pending reference buffer protects six short approaches from ordinary click traffic while the current model is under evaluation. A short movement with a steady starting gaze can wait up to 650 ms after stopping for a reliable ending sample. A blink or tracking loss still invalidates its starting gaze.

Counters prefixed with `short rejected` are a breakdown of the pooled reasons. They started with this build and overlap those totals. The reference-only counters are subsets of accepted clicks. Older events cannot be broken down retrospectively. The number of accepted clicks can grow while the retained total stays constant because the pending buffer rotates.

Run `/tmp/PassiveReplay --regions` after compiling the replay tool above. The offline comparison excludes one occupied cell of a 4 × 3 grid per fit, gives each scored region equal weight and keeps the approval checks separate. The direct model can abstain. The bounded adjustment uses the original estimate when it abstains. Only clicks with a usable baseline contribute to the bounded comparison.

The movement comparison leaves out each saved relative movement in turn and tests reduced gains after a 32-point cap. It uses mouse motion as a proxy for gaze. A click and a movement can come from the same interaction, so these exploratory scores cannot establish live gaze accuracy or justify enabling an adjustment. Use ScreenBench with `--grid --regional` to check stationary drift and simulated steps, including 5, 7 and 9 points.

### Diagnosing a change in LG accuracy

Compile the read-only tools from this directory.

```sh
swiftc -O Core.swift Stability.swift Passive.swift LGDiagnostics.swift -o /tmp/lgdiagnose
/tmp/lgdiagnose
swiftc -O Core.swift Stability.swift Passive.swift ScreenBench.swift -o /tmp/LGcompare
/tmp/LGcompare --grid --regional
/tmp/LGcompare --grid --regional --unadjusted
/tmp/LGcompare --grid --regional --soft-edges
```

LGDiagnostics counts raw mapped frames after one second and reconstructs the iris model's vertical projection from the saved click features before clipping. This estimate excludes Vision and uses one representative feature vector per click. It cannot identify which input was missing on an individual ring frame. The head-height term is one contribution to the prediction and can covary with other features.

The regional comparison holds out whole target cells. A missing prediction is charged one screen diagonal so that models cannot benefit from dropping difficult examples. The pending score uses the frozen rows for training and the pending references as click proxies. These labels can be concentrated in a few regions. The correction gate comparison uses only rows with historical baselines. It compares the existing offset rule (-1) with directional agreement from all features (2) or angles plus iris (3). None of these exploratory comparisons approve a model. Mapping changes invalidate prior approval checks.

ScreenBench excludes rings without a usable second-half reading. The static mapping test measures how much each horizontal and vertical step is stretched before cursor smoothing. The unadjusted option removes manual anchors in memory. Soft edges blends the anchors using inverse distance while retaining the original overall weight. All three runs preserve the saved calibration.

### Pose recovery in Preview and practice

With C922, LG 3440 × 1440, Combined and Passive learning selected, the app fits two regressions on the frozen training clicks. One uses the GazeTR angles and eight iris and head measurements. The other adds the remaining face features. The model needs at least 24 examples spread over six grid cells. The averaged result is in screen coordinates and bypasses the old head coefficient and manual offsets. Recovered positions are excluded from baseline labels and desktop control.

During short gaps Preview can use a new stabilized pose displacement below 48 points relative to the last paired gaze position. Four missed frames spanning at least 105 ms in a 290 ms window, or 600 ms of a clipped primary prediction disagreeing by over 420 points, allow a transition to independently stabilized pose estimates. Three consecutive estimates within 30 points of their median can start a provisional hold. The existing four-reading check still handles wider clusters. The full anchor still needs eight samples. Both models must accept the face scale, agree within 300 points and pass the screen bounds check. Closed eyes, multiple subjects, tracking errors and missing iris landmarks interrupt recovery. Estimates expire after 160 ms. A sustained 450 ms of healthy primary tracking returns Preview to its original mapping. The stationary and large motion thresholds remain in place. At the lower transformer cadence, two quiet 12-frame windows can also trigger a bounded fine movement.

Hover over the learning status to see numerical counts for the session. Recovered frames count only primary gaps with an open eye signal and an iris sample. They include the time needed for the primary filter to warm up in the denominator. Coverage measures availability, not accuracy. Click tests store recovered preview coordinates separately from the raw baseline, so old recordings with missing gaze never acquire fabricated readings.

Run the comparison locally with the following commands.

```sh
swiftc -O Core.swift Stability.swift Passive.swift PoseBench.swift -o /tmp/posebench
/tmp/posebench
swiftc -O Core.swift Stability.swift Passive.swift LGDiagnostics.swift -o /tmp/posecheck
/tmp/posecheck
```

PoseBench compares the existing and pose-specific movement filters at 12 Hz using the same simulated shifts across 24 LG locations. The -1 row uses saved mouse displacement vectors. The stress case reuses combined tracker noise and the quiet case scales that noise to 2 percent. Neither reconstructs missing camera frames. LGDiagnostics compares predictions from saved feature vectors with click positions and reports how many predictions were withheld.

In gaze-only Preview, multiple hands disable gesture input while leaving the face tracker available. Multiple faces still interrupt gaze. Active desktop control and hand-driven modes continue to reject ambiguous input.


The recovery counters are session totals. Short bridges are included in recovered open-eye frames. Skipped open-eye frames are broken down into stale or absent samples, rejected model predictions, filter warm-up and waiting for a safe transition. Frames with invalid eye input, such as blinks, are reported separately. An accepted position can be stationary. The counters measure output availability, not cursor movement or accuracy.

The distant pose path checks face width relative to training, interocular span per face pixel and agreement of the joint prediction with a model based on eye directions. The normal desktop model retains its original distance checks. Run PoseBench with `--hold` for just the recorded timing simulation and 12-second noise loops. The timing simulation supplies a fixed accepted feature vector to isolate switching behavior.

### Diagnosing skipped frames

The learning status tooltip breaks rejected frames down by invalid features, face scale, eye geometry, failed regressions, model disagreement and bounds. One disagreement can be retried only after two consistent accepted observations within 200 ms. The fresh joint estimate must agree with the prior fixation and the filtered inputs must independently pass all normal gates. A retry cannot seed another retry. Early recovery counts camera frames while successful retries count model samples. Both are already included in the corresponding totals.

For small steps below 28 points the filter permits full gain only on a quiet axis with stable early and late measurements and at most one outlier. Larger or less certain steps retain the existing gain. Run PoseBench with the same saved data before and after changes to compare stationary holds, movement error and switching behavior. Its second column of movement errors includes the pose filter, while the first uses the standard fixation filter.

### Off-center Preview and fine-step replay

When the eye midpoint falls more than 4.5 training standard deviations from its mean on either camera axis, the backup uses face-relative features. A second model using eye angles and normalized iris positions must agree within 200 screen points. Face scale, geometry, screen bounds, freshness and blink checks remain in effect. The shifted pose count overlaps the distant pose count. A shifted prediction is excluded from the usual disagreement retry.

The pose filter allows up to four outliers on a noisy axis for a 12 to under 48 point step if each of the three blocks confirms at least 85 percent of the shift. The other gates still apply. Use `/tmp/posebench --phase 9` to change both the noise starting point and simulated direction. Compare phases 0, 9, 21, 32 and 57 using the same saved traces. The translated pending check in LGDiagnostics changes only camera coordinates, so its results cannot establish performance at a new distance.
