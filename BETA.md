# Explore the Hushsignal demo

Use the offline demo to try the controls with synthetic cameras. The [device test plan](REVIEW-DEMO.md) covers additional checks with a compatible test server.

## Walkthrough

No credentials, network or camera permissions are needed to review the demo. Start on the sign-in screen and tap **Try offline demo**. Harbor and Cove are bundled illustrations with generated chimes. Both start muted.

1. Tap the speaker on Harbor for foreground sound. Switch to headphones to keep it playing when leaving the app. Select headphones on Cove as well. The two sounds have different pitches and rhythms. The speaker mutes that scene in both modes.
2. Tap a scene to expand it. Full-screen starts that scene’s foreground sound. Pinch to zoom and drag to pan. Tap the zoom indicator to return to 1×. Swipe horizontally to switch scenes and transfer the sound. Background listeners stay selected. The picture-in-picture control is available on devices that support it. Tap it explicitly. Check that switching apps without tapping the control leaves PiP off.
   In full screen, optionally tap the camera icon to add a still to Photos. The offline illustrations are 640 × 360. Allow add-only access if you want to save one. To check HD selection, use the separate [synthetic simulator fixture](GUIDE.md#snapshot-regression).
3. Open **Recordings** using the clock icon. Tap a Chime or Sailboat row to replay a sample. If the live listener is still active, choose **Stop live sound to hear the recording**. The three short recording intervals in the current hour use the same scene. Tapping the timeline outside a sample shows a gap. Drag the timeline across the twelve-hour window. Try the zoom slider and turn your device sideways to see the video and timeline together.
4. Close the viewer. Pin both scenes using headphones and wait until both say **Playing**. Tap **Simulate audio loss**. Harbor should show **Not listening** with an increasing duration. Expect one short falling tone, continued Cove chimes and automatic return of Harbor's lower chime. **In 20s** schedules the same test for a pinned room so you can lock your device first. The cancel button names the target.
5. With both scenes pinned, check the Lock Screen for two numbered rooms. During **In 20s**, expect a drop to one listening room, then a return to two once audio resumes. Authenticate and unlock to use the buttons. Tap **Open** to return to Hushsignal. Lock again, dismiss the card and check that both sounds continue. Mute both scenes, pin again, then authenticate on the Lock Screen and tap **Stop All**, then **Confirm Stop All** within 15 seconds. Both scenes should stop.
6. Tap **Exit demo**. The demo uses no account and never submits the sign-in form. It does not test a real network, server or certificate.

A real connection requires the viewer’s own compatible Frigate installation. Hushsignal is a convenience viewer. Audio can stop after interruptions, network loss or session expiry. Do not rely on it for emergency alerts or safety monitoring.

## What to test on two physical devices

- Check that both scenes are visible, both chimes are independently audible, and muting one leaves the other audible. Verify foreground versus background behavior with the device locked and another audio app playing. Try headphones, route changes and PiP.
- With both rooms pinned, play a podcast through AirPods. Lock the phone and wake it with Face ID out of view. Check that the card uses generic room numbers and its controls require authentication. Authenticate while keeping the Lock Screen visible. Tap **Stop All**, then **Confirm Stop All**. Verify both rooms stop, Hushsignal stays in the background and the podcast continues. Separately check that disabling, dismissing or expiring the card leaves playback alone.
- On an authorized server, check live stream selection, automatic reconnect and playback of recordings. Note the Frigate release, transport and codec in feedback. Omit hostnames, credentials, camera names, private images and audio.
- Check sign-in through iOS Password AutoFill and a corrected server address.
