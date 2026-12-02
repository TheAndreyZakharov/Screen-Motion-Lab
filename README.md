# Screen Motion Lab

Local macOS screen composition for preview, recording and OBS via Syphon.

## Webcam

Open **Webcam** in the sidebar, enable the camera layer and choose a device. The setup preview shows the full camera image: drag any edge of its white crop frame to resize the selected area, or drag inside the frame to move it without changing its size. The removed area darkens. Cropping happens before the **Original**, square, rounded, circle or star shape is applied. Set zoom and placement on the 16:9 canvas, which previews the same crop and shape used in the output. Switch that canvas between minimum and maximum webcam size to inspect both limits. **Adapt webcam size to the available space** is on by default. Minimum and maximum width bound that size, and changes between windows animate smoothly. The green ring in the setup preview is an optional portrait guide. The webcam stays fixed; it does not follow your face. A separate switch blurs the webcam. **Advanced settings → Hotkeys** contains shortcuts for webcam on/off and webcam blur on/off. In **Capture**, choose **Webcam only** to send the whole camera frame. Switching back resumes the previous screen source automatically. On first capture with Screen Recording access already granted, the main display is selected automatically. macOS asks for camera access when the webcam is first enabled.

**Advanced settings → Appearance → Output frame corners** can round the four corners of the finished frame, with black behind them. It applies to preview, recordings and OBS output and starts disabled.

The camera layer is composited after the screen or window. **Active app** and **Specific window** shift the focused window away from the webcam when there is room. Adding a webcam does not reduce the size of a specific window. Preview, recordings and Syphon receive the same finished frame.

## Chat and donations

Open **Integrations** directly below **Webcam** in the sidebar. Add a chat, donation or general browser source, then paste its HTTPS browser-source URL (or a local `http://localhost` URL). Drag its rectangle on the output canvas to set an exact fixed position; drag the lower-right handle or use the width and height sliders to set its size. Sources keep their chosen zones while the captured app, display or mode changes. Overlapping zones are highlighted unless overlap is allowed. Up to eight web sources can be active. Browser-source pages run locally in WebKit; only add links you trust.

## Local build

Run `./scripts/build-local.sh`. The app, ZIP and SHA-256 checksum are written to `build/Local/`. The script uses a local ad-hoc signature and does not require an Apple Developer Team.
