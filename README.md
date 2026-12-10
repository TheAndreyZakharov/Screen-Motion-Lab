<div align="center">

<img src="forreadme/ScreenMotionLabIcon.png" alt="Screen Motion Lab logo" width="300"/>

# Screen Motion Lab

**Real-time screen composition for macOS**

**One live composition for recordings, streams and video calls**

[![Русский](https://img.shields.io/badge/README_Language-Русский-blue)](https://github.com/TheAndreyZakharov/Screen-Motion-Lab/blob/main/README_RU.md)
[![English](https://img.shields.io/badge/README_Language-English-brightgreen)](https://github.com/TheAndreyZakharov/Screen-Motion-Lab/blob/main/README.md)

</div>

Screen Motion Lab is a macOS application for composing screen video in real time. It follows the active window or pointer, frames an individual application, combines displays, and layers cameras and web widgets over the result. Framing, motion, blur and overlays are applied in real time, so the same scene can be used for both livestreaming and video recording.

With motion enabled, the view glides between active windows and adjusts its zoom gradually. Adaptive webcam overlays can move and resize smoothly as the layout changes, both on stream and in recordings.

The composition can be recorded to MP4 in Screen Motion Lab, published to OBS Studio through Syphon, or presented as a camera to a compatible video-call application. OBS handles streaming to the chosen platform, and its microphone and system audio inputs can be managed from Screen Motion Lab.

Screen Motion Lab is especially useful when sharing a large, high-resolution display or a workspace spread across several monitors. Text and controls that are easy to read on the desktop can become too small to make out once the whole workspace is scaled down to fit the video frame. This is especially noticeable when important material is spread across several displays or when several small windows are open on a large monitor, even if they’re comfortable for the presenter to work in. Increasing the interface scale in macOS affects the entire desktop and can mean resizing or rearranging windows. I find it impractical to redo my layout just for a stream or recording. Screen Motion Lab can combine the displays into one canvas, follow the active window or the pointer, and adjust the zoom smoothly so viewers can clearly see the area in use while the presenter keeps their usual desktop scale.

I like to keep my IDE, Terminal, Finder and the windows for my current project visible at the same time. I use both monitors for those windows, so I want to be able to show both displays together and zoom in when a particular window or part of the screen needs a closer look. Screen Motion Lab lets me do that by combining the displays into one canvas and moving smoothly between the overview and a closer view of the active window or the area around the pointer. Viewers can see the details in a stream or recording, and I can keep working at a scale that’s comfortable for me.

My displays and how they’re connected

- Main display — 32-inch ASUS VP32UQ with a 4K panel. I use the 2K mode in macOS so text and controls appear roughly the same physical size on both monitors.
- Secondary display — 24-inch ASUS VA247HE at Full HD.
- Dock — UGREEN CM615. The M2 MacBook Air natively supports one external display, so I connect both monitors through the dock using DisplayLink.

## Demos

These short clips were recorded in OBS Studio and show how the capture modes, transitions, cursor tracking, and blur look in motion.

<div align="center">

<table>
  <tr><th colspan="2">Active app — switching windows with background blur on</th></tr>
  <tr>
    <td><img src="forreadme/1.webp" width="400" alt="Switching active windows with background blur, first example"/></td>
    <td><img src="forreadme/2.webp" width="400" alt="Switching active windows with background blur, second example"/></td>
  </tr>
  <tr><th colspan="2">Active app — switching windows with background blur off</th></tr>
  <tr>
    <td><img src="forreadme/3.webp" width="400" alt="Switching active windows without background blur, first example"/></td>
    <td><img src="forreadme/4.webp" width="400" alt="Switching active windows without background blur, second example"/></td>
  </tr>
  <tr><th colspan="2">Entire screen — Follow cursor with all monitors as one canvas</th></tr>
  <tr>
    <td><img src="forreadme/5.webp" width="400" alt="Following the cursor across the combined desktop, first example"/></td>
    <td><img src="forreadme/6.webp" width="400" alt="Following the cursor across the combined desktop, second example"/></td>
  </tr>
  <tr><th colspan="2">Specific window — capturing one window on a separate background</th></tr>
  <tr>
    <td><img src="forreadme/7.webp" width="400" alt="Capturing one window on a separate background, first example"/></td>
    <td><img src="forreadme/8.webp" width="400" alt="Capturing one window on a separate background, second example"/></td>
  </tr>
  <tr><th colspan="2">Specific window — Follow cursor within the selected window</th></tr>
  <tr>
    <td><img src="forreadme/9.webp" width="400" alt="Following the cursor within the selected window, first example"/></td>
    <td><img src="forreadme/10.webp" width="400" alt="Following the cursor within the selected window, second example"/></td>
  </tr>
  <tr>
    <th>Active app — Follow cursor with blur around the active window</th>
    <th>Always blur applications — blurring a protected window</th>
  </tr>
  <tr>
    <td><img src="forreadme/11.webp" width="400" alt="Active app mode following the cursor with blur around the active window"/></td>
    <td><img src="forreadme/12.webp" width="400" alt="A protected application window is automatically blurred"/></td>
  </tr>
  <tr><th colspan="2">Entire screen — showing both monitors in full on one canvas</th></tr>
  <tr>
    <td><img src="forreadme/13.webp" width="400" alt="Full view of both monitors on one canvas, first example"/></td>
    <td><img src="forreadme/14.webp" width="400" alt="Full view of both monitors on one canvas, second example"/></td>
  </tr>
</table>

</div>

## Installation and first launch

### System requirements

- A Mac with **Apple silicon** and **macOS 15 Sequoia or later**. The application is built for ARM64.
- OBS Studio is needed for the OBS workflow. Use the macOS build of OBS with **Syphon Client**. **OBS 28 or later** includes the WebSocket server used for scene and audio controls. [OBS remote control guide](https://obsproject.com/kb/remote-control-guide)
- OBS is optional for local MP4 recording and replay clips. The native virtual camera requires a compatible signed build and macOS approval of its system extension.

### Installing a release

1. Download `ScreenMotionLab-macOS-arm64.zip` and `ScreenMotionLab-macOS-arm64.zip.sha256` from [GitHub Releases](https://github.com/TheAndreyZakharov/Screen-Motion-Lab/releases). Save both files in the same folder.
2. In Terminal, open that folder and run `shasum -a 256 -c ScreenMotionLab-macOS-arm64.zip.sha256`. A successful check prints `ScreenMotionLab-macOS-arm64.zip: OK`.
3. Extract `ScreenMotionLab-macOS-arm64.zip` and move **Screen Motion Lab.app** to **Applications**.
4. Open Screen Motion Lab, complete the welcome steps, and choose a display or window in the macOS picker. The wizard can also be completed later from the relevant settings.
5. Check the composed frame in **Capture**. For a standalone recording, open **Output → Start recording…**. For OBS, enable **Publish to Syphon** and follow the setup below.

### Opening the ad-hoc build on macOS

The current ZIP contains an **ad-hoc signed** build without a Developer ID signature or Apple notarization. Gatekeeper may block the first launch after download. Use the steps below for the ZIP from this project's GitHub Releases after its SHA-256 check returns `OK`.

1. In Finder, try opening **Screen Motion Lab.app** from **Applications**.
2. If macOS blocks it because it cannot verify the developer, open **System Settings → Privacy & Security**, scroll down to **Security**, and select **Open Anyway** for Screen Motion Lab.
3. Select **Open** in the confirmation dialog. [Apple Support](https://support.apple.com/en-us/102445)

Alternatively, Terminal can remove the quarantine attribute from this copy of the app. After moving it to **Applications**, run the command below and open it again in Finder.

```bash
xattr -dr com.apple.quarantine "/Applications/Screen Motion Lab.app"
```

### macOS permissions

| Permission | When it is needed |
| --- | --- |
| **Screen & System Audio Recording** | The macOS picker grants access to the selected source. Full access is used for features that enumerate or switch windows and displays, such as multi-monitor capture, window isolation and some privacy masks. Screen Motion Lab can request and recheck it in **Advanced settings → Privacy**. |
| **System Audio Recording Only** | macOS can prompt separately for the Core Audio device used by **Send computer audio to OBS**. This audio path is separate from Syphon. |
| **Camera** | Screen Motion Lab needs permission for camera overlays and **Webcam only**. The receiving application may also request camera access when a virtual camera is selected. |
| **Microphone** | Screen Motion Lab uses it for local monitoring and recording. OBS requests its own access when it opens a microphone input. |
| **Input Monitoring** | Used for click effects and **Click Focus**. Permission can be requested from the relevant camera or cursor settings. |
| **System extension approval** | Needed when installing the native virtual camera. Open **System Settings → General → Login Items & Extensions** when macOS requests approval. |

If full screen access has just been granted, use **Recheck** in **Privacy**. If macOS still requires a new process, use **Restart app** on that card. Once access is available, select the source again if the previous session could not be restored.

## How it works

```mermaid
flowchart LR
    S["Display or window"] --> R["Live composition"]
    C["Cameras and window regions"] --> R
    W["Web overlays"] --> R
    R --> P["Preview"]
    R --> F["MP4 and replay clips"]
    R --> Y["Syphon video to OBS"]
    R --> V["Virtual camera"]
    A["System audio and microphone"] --> O["Separate OBS audio inputs"]
```

## Workspace and capture

The sidebar provides **Capture**, **Live Checks**, **Output**, **Audio**, **Webcam**, **Integrations** and the expandable **Advanced settings** group. On narrower windows the workspace adapts to the available width. The sidebar can be collapsed and reopened, and the bottom status card shows capture state together with the Mac chip and installed memory.

### Entire screen and multiple monitors

**Entire screen** presents the chosen display at its original proportions. **All monitors as one canvas** reflects the arrangement set in macOS, including displays with different heights or offsets. The composition background fills unused areas of the canvas.

<div align="center">

<img src="forreadme/1.jpg" alt="Entire screen mode with two arranged displays" width="600"/>

</div>

- **Select source / Change source** opens the system picker. A manual list of displays and windows is available as a fallback.
- **Follow cursor** can be used with Entire screen, Active app and Specific window. **Cursor zoom** sets the magnification. The pointer can move within a small dead zone before the frame follows it smoothly. In a window scene, motion is constrained to the chosen window.
- The multi-monitor switch controls the desktop source. Specific window still composes the chosen window, and Webcam only uses the main camera as the base.

### Active app

**Active app** follows the window currently in use. It fits the target into the output, so switching between apps changes framing while the source continues running. With multiple displays available, the camera can follow the active work across them.

<div align="center">

<img src="forreadme/2.jpg" alt="Active app following the editor window" width="600"/>

</div>

The **Following** indicator identifies the target. **Follow cursor** adds pointer-based panning within that target. Expert tracking and per-application rules are available under **Advanced settings → Camera**.

### Active app with background blur

**Blur other windows** is enabled when switching to Active app. It keeps the target sharp and softens the surrounding captured desktop. In Entire screen the equivalent **Sharp area** identifies the window kept in focus. Blur strength is configured in **Privacy**, and protected windows can have independent rules.

<div align="center">

<img src="forreadme/3.jpg" alt="Active app in focus with blurred surroundings" width="600"/>

</div>

### Specific window

**Specific window** captures the chosen window over a separate background. The picker under **Window** selects the target. The window is fitted into the composition with its proportions preserved, and its position, scale, margin and opacity can be adjusted in **Appearance**.

<div align="center">

<img src="forreadme/4.jpg" alt="A single editor window on the Screen Motion background" width="600"/>

</div>

The preset uses the Screen Motion background. A static or animated gradient, a still image, a GIF or a video can fill the space around the window. If the chosen window is unavailable, the missing-source placeholder can hold its place until capture returns.

### Webcam only

**Webcam only** uses the main camera as the full-frame source. Its image is fitted without the overlay crop or shape. Enabled secondary layers can still appear above it. Switching back to screen capture can restore the previous selection.

<div align="center">

<img src="forreadme/5.jpg" alt="Full-frame Webcam only preview" width="600"/>

</div>

### Camera overlays with automatic framing

A camera can occupy a corner or edge, or be placed freely in the layout editor. In Active app and Specific window, the composition can shift the window away from the camera and resize the overlay within its configured limits. In Entire screen, the camera is drawn over the desktop composition.

<div align="center">

<img src="forreadme/6.jpg" alt="Circular camera overlay alongside an active editor window" width="600"/>
<img src="forreadme/7.jpg" alt="The same camera placement while the target changes to Finder" width="600"/>

</div>

**Webcam** controls each layer’s crop, shape, position and size. The portrait guide helps frame the shot manually.

### Smooth reframing and layout transitions

- **Switching windows.** In **Active app**, the view pans and adjusts its zoom gradually as focus moves to another window. If focus changes again during the move, the framing continues toward the new target from its current position.
- **Switching capture modes.** On the same captured display, switching between **Active app** and **Entire screen** moves the view smoothly between the active window and the full desktop. When a mode opens a different capture source, the new feed appears once its first frame is available.
- **Resizing and moving webcam overlays.** As windows and capture layouts change, adaptive overlays ease toward their new size and position. Each layer stays within its **Minimum width** and **Maximum width** settings, so it can grow into available space and shrink as the composition needs more room.
- **Tuning the motion.** In **Advanced settings → Camera**, set the pace of panning and zooming and choose how the view travels over longer distances, such as zooming out to an overview before moving to the next window. **Instant cut** is available for long moves. **Reduce camera motion** and the macOS **Reduce Motion** setting apply the new framing immediately.

## Live Checks

**Live Checks** shows the health of capture, video output, recent frame skips, privacy, OBS video and audio, and local microphone monitoring. Enabled cameras, web overlays and replay have their own status rows when applicable.

<div align="center">

<img src="forreadme/8.jpg" alt="Live Checks status and performance metrics" width="600"/>

</div>

- **Green** means ready, **yellow** means waiting, inactive or requiring attention, and **red** indicates an error. A yellow microphone monitoring indicator can simply mean that local listening is off.
- **System CPU**, **Capture FPS**, **Output FPS** and **Render skips** show system load and how frames reach the composition. Detailed measurements are available in **Performance**.

### Compact monitor

**Open compact monitor** opens a separate, resizable status window. The pin keeps it above other windows. At a very small height, the checks remain accessible by scrolling.

<div align="center">

<img src="forreadme/9.jpg" alt="Pinned compact Live Checks window" width="194"/>

</div>

## Profiles, preview and live controls

The header shows capture status, the emergency hide control and the profile toolbar. The preview below shows the final composition at its configured aspect ratio, including camera layers, web overlays, backgrounds and privacy effects.

<div align="center">

<img src="forreadme/10.jpg" alt="Capture workspace with profiles, sources, preview and metrics" width="600"/>

</div>

- **Presets** applies one of eight configurations to the current profile. **Developer** follows work across windows, **Presentation** keeps slides steady, **Tutorial** emphasizes the pointer and clicks, and **Cinematic** uses slower movement and expressive framing.
- **Responsive** responds quickly to interaction, **Minimal** reduces effects, **Performance** favors lower rendering cost, and **Manual** holds a manually chosen framing.
- The adjacent profile picker switches between saved profiles. The buttons on the right create and duplicate profiles. The menu renames, resets, deletes, imports or exports profiles. Import can merge profiles or replace the existing list after confirmation.
- **Open preview** opens a separate video window. **Pause preview / Resume preview** controls local preview drawing, while live video and audio continue. Some screenshots show earlier labels, including **Freeze** in the preview and **Refresh audio** in Audio. The instructions describe the current controls.
- **Freeze / resume frame** remains available through a hotkey, Screen Deck or the menu bar and holds the frame used for the live composition. **Stop output** stops capture, sends a black frame to the connected OBS video source and silences the local system audio device and mutes the managed microphone while OBS WebSocket is connected. Starting capture restores the previous mute choices.
- **Hide output** activates the emergency privacy shield. Use the same control to show the output when privacy checks permit it. This is available from the header, preview window, menu bar and shortcuts.
- The capture card reports input FPS, source dimensions and capture state. Its resolution label describes the composed output.

## Output

**Output** controls the processed video, its publication to local applications and the sources included in recordings. Changes to capture size and cadence can be applied while a source is running.

| Setting | Behavior |
| --- | --- |
| **Live output** | **Publish to Syphon** starts the local video server. **Start publishing when Screen Motion Lab opens** enables it at launch and is enabled by default. Status indicates publication, client presence or recovery. |
| **Send computer audio to OBS** | Exposes the separate local system audio input. It is enabled by default and can be controlled independently of the local recording audio settings. |
| **Resolution and FPS** | Presets are 720p, 1080p, 1440p and 4K. Available rates are 24, 25, 30, 50, 60 and 120 FPS. A new profile starts at 1920 × 1080 and 60 FPS. Actual delivery depends on the source, destination and rendering load. |
| **Codec and color space** | Choose H.264 or HEVC, and sRGB/SDR, Display P3 or HDR/Display P3 PQ. HDR selects HEVC Main 10 for recording. Syphon uses an SDR sRGB surface for wide-gamut output and the native camera receives SDR video. |
| **Recording audio** | **Include system audio in recordings** and **Include microphone in recordings** are independent. Use the input picker and refresh button to select the microphone. The recorder writes microphone audio as a separate synchronized track. |
| **Destinations** | **Start recording…** opens a save dialog for an MP4. **Stop recording** finalizes the file. Use it to finish a local recording. The card reports recorder state and shows the latest recording name. The recording receives the same composed frames as the preview. |

## Audio

**Audio** manages application playback, the broadcast microphone and local microphone monitoring. Syphon delivers the video, while a Core Audio device and a separate microphone source deliver audio to OBS.

<div align="center">

<img src="forreadme/11.jpg" alt="Computer audio, broadcast microphone and local monitoring settings" width="600"/>

</div>

### Computer audio

- **Signal** shows the level at the local capture device. The **OBS** meter appears when WebSocket is connected and shows the level reported by OBS.
- **Output volume** changes the managed OBS channel from 0 to 200 percent, and **Reset** returns it to 100 percent. The Mac speaker volume is independent.
- **Mute app audio** silences the audio captured by Screen Motion Lab. **Repair audio** rebuilds the local audio route. The application also detects a stalled or silent capture during active playback and attempts to recover it.
- In direct mode, add **Audio Input Capture** in OBS and select **Screen Motion Lab System Audio** or the device name displayed in **Audio**. The channel fader is adjusted in OBS.

### Broadcast microphone and local monitoring

- **Microphone input** selects a specific device or **System default**. With WebSocket connected and **Add microphone automatically to OBS** enabled, Screen Motion Lab manages one system audio input and one microphone input for the chosen OBS scene. Existing unrelated OBS channels are managed in OBS.
- **Broadcast channels** offers **Stereo** or **Mono**. **Microphone volume**, **Reset**, the signal meter and **Mute broadcast microphone** operate on the managed source. A microphone added directly in OBS can be muted or downmixed in the OBS Audio Mixer.
- **Listen to microphone** routes the input to a local listening device. **Listen on** selects the output, **Listening volume** sets the monitoring level, and **Mono monitoring** plays an audible channel in both ears when the input is one-sided. These controls are independent of the broadcast microphone. Headphones help avoid acoustic feedback.
- Microphone listening and both broadcast mute actions can be assigned to global shortcuts or Screen Deck buttons. Microphone mute from Screen Motion Lab requires a connected OBS WebSocket and the managed microphone source.

## Webcam

The **Webcam** workspace is a layer editor for the main camera and additional sources. Every layer has its own visibility, crop, zoom, blur, shape and position. The composition can use up to 16 additional layers alongside the main camera.

<div align="center">

<img src="forreadme/12.jpg" alt="Webcam source list, crop editor and placement canvas" width="600"/>

</div>

### Adding camera devices and window regions

1. Under **Camera sources**, enable **Main camera**, then choose a camera or **System default**. Select **Add source → Camera devices** for other devices. A running virtual camera, such as OBS Virtual Camera, appears as a device after **Refresh sources**.
2. To use a video call tile or an area of another application, select **Add source → App window**, choose a window, and define the crop for that layer. **Allow window capture** is available if macOS has not granted access.
3. To extract several participants from one call, choose **Add region from this window** for each additional area. The regions share one window capture and have independent layout and crop settings. If the original window changes, use **Reconnect window** to reassign the source.
4. Source rows use colored numbers to identify layers. Select a row to edit it, use **Show** to toggle it, or remove an additional layer. The numbers appear only in the editor. Windows covered by privacy or always-blur rules cannot be reused as clear camera regions.

### Crop, shape and placement

- Drag the crop handles on the full source frame. The shaded area is excluded. Drag inside the retained area to reposition the entire crop at its current proportions. **Zoom** ranges from 1× to 4×, and **Reset crop** clears the crop edges.
- **Show portrait guide in the editor** makes it easier to frame the head and shoulders manually. The guide is visible only in the editor. **Blur this layer** softens the chosen camera, with intensity set in **Privacy**.
- **Original** uses the cropped source proportions. **Square**, **Rounded**, **Circle** and **Star** apply their shapes after cropping. The placement preview shows the current crop and shape.
- In **Placement and shape**, drag a numbered layer on the canvas or click a position for the selected layer. The guides help align overlays to edges and corners. **Minimum / Maximum** previews each size limit on the same canvas.
- **Adapt this layer to the available space** is enabled by default. It lets the layer use more room where available and shrink toward its minimum as framing changes. **Minimum width** and **Maximum width** are percentages of the output width. With adaptation off the layer uses a fixed configured size.
- Use the camera visibility and blur hotkeys or Screen Deck buttons for the main webcam. For a full camera presentation, select **Capture → Webcam only**.

## Integrations

**Integrations** configures persistent web overlay positions, the OBS control connection, Syphon publication and the two options for virtual camera output.

<div align="center">

<img src="forreadme/13.jpg" alt="Web overlays, OBS WebSocket, Syphon and virtual camera settings" width="600"/>

</div>

### Chat, donations and web overlays

1. In the widget provider's dashboard, copy the **browser source or overlay URL** for the widget. In Screen Motion Lab, choose **Add chat**, **Add donations** or **Add web source**, then paste the URL and give it a name.
2. The app accepts HTTPS and local HTTP on `localhost` or `127.0.0.1`. Web content is rendered in the application. Links may grant access to private widgets, so published screenshots and profile exports should be checked before sharing.
3. Select the rectangle on the canvas. Drag it to move it and drag its lower-right handle to resize. Alternatively, use **Snap zone to…** and adjust **Width** and **Height**. The X and Y readout shows the position as a percentage of the final canvas.
4. Each zone is fixed relative to the output. Display switches, window changes and reframing leave it in place. **Allow overlap with other web sources** marks an overlap as intentional in the editor. Intersections are flagged otherwise, and the configured rectangles stay in place.
5. Use **Show** to hide or restore the layer, and the trash button to remove it. Up to eight web sources can be configured. The layer status is available in **Live Checks**. A widget that fails to load is retried. Visual updates use periodic WebKit snapshots, so rapid animation may update more slowly than the main video.

### OBS WebSocket setup

WebSocket is the control connection. It is used for scene inspection, changing scenes and source visibility, managing audio, and controlling OBS Virtual Camera. The video connection is configured separately through Syphon.

1. In OBS Studio, open **Tools → WebSocket Server Settings**, enable the server, leave authentication enabled, and note the port and password. The standard port is **4455**.
2. In **Integrations → OBS Studio**, use **Open OBS Studio** when needed. For OBS on the same Mac, enter **127.0.0.1**, the configured port and the password, then select **Connect and check**. The password is saved in macOS Keychain.
3. Local OBS normally uses WS. **Use secure WebSocket (WSS)** requires an endpoint configured for TLS. When connecting over an untrusted network, use WSS through a suitable endpoint. Screen video and the virtual audio device are local to the Mac even when the control connection is remote.
4. After connection, the card shows the OBS version. Use **Refresh scenes** to update the list, **Inspect scene** to choose which scene to inspect, and **Make program scene** to send it to Program. The switches below set visibility for items in the inspected scene.
5. **Reconnect automatically after connection loss** retries with increasing delays up to 30 seconds. **Disconnect** stops the retries. With **Send computer audio to OBS** enabled, the app prepares audio sources for the selected scene.

**Enable full OBS controls from this app** in **Audio** is an alternative for local setup. Confirm it after any OBS stream or recording has finished. It closes local OBS, backs up its existing WebSocket configuration when available, enables authenticated access, preserves a configured port and password or supplies valid defaults, reopens OBS, and connects.

### Syphon and virtual cameras

- Under **Syphon output**, **Publish processed frames** is the same output switch as in **Output**. The card distinguishes the server state from client presence. **Restart server** restarts publication so a client can reconnect after a configuration change.
- To use **OBS Virtual Camera**, first configure the Syphon source in OBS and establish the WebSocket connection. In the OBS Virtual Camera settings, choose that source or a scene containing it, then enable **Use OBS Virtual Camera (local)** in Screen Motion Lab with capture active. Choose **OBS Virtual Camera** in the receiving application. [OBS Virtual Camera guide](https://obsproject.com/kb/virtual-camera-guide)
- The native route is **Screen Motion Lab Camera**. With a compatible signed build in **Applications**, select **Install or activate camera**, approve the system extension if prompted, then turn on **Publish processed frames to the virtual camera**. The native stream is 1920 × 1080 SDR at up to 60 FPS. The extension can be removed after publishing is disabled.
- The local ad-hoc build supports the OBS route. For calls, audio is selected separately in the receiving application. Avoid choosing the same virtual camera as both input and destination in the same composition, which can create a feedback loop.

## Advanced settings

Expand **Advanced settings** in the sidebar for scene composition, expert framing, appearance, privacy, global shortcuts, Screen Deck, performance, diagnostics and general application settings.

### Scene

**Scene** controls the base layer and its fitting rule, plus window blur and the list of applications that are always blurred.

<div align="center">

<img src="forreadme/14.jpg" alt="Scene source, placement, blur mode and always-blurred application list" width="600"/>

</div>

- **Scene mode** supports **Screen** or **Window on background**. In the second mode, choose the **Foreground window**. The desktop remains hidden while the intended window capture is being verified.
- **Fit** preserves the full image, **Fill** covers the canvas and may crop the edges, and **Smart Fit** uses Fill when the cut would be no more than 12 percent. **Custom** exposes placement scale from 0.5× to 2× and normalized horizontal and vertical positions.
- **Blur** offers **Off**, **Selected windows**, **Background** and **Entire frame**. Selected windows uses the per-window Blur flags from Privacy. **Strength** controls intensity, and **Mask padding** extends selected masks around the window.
- In screen composition, **Keep sharp** chooses the window that remains clear in background blur. If a required focus window cannot be resolved, the whole frame can remain blurred. In a window scene, the same effect softens a custom background image while the selected window stays clear, subject to its own privacy rules.

#### Always blur applications

The **Always blur applications** list covers windows belonging to a matching app in every screen/window capture and blur mode. **Passwords** is protected by default. **Add application…** selects an installed app, and custom entries can be removed. Associated popups and dialogs are covered when macOS identifies them as windows of the same application.

<div align="center">

<img src="forreadme/15.jpg" alt="Automatic blur applied to a Passwords window in the active composition" width="600"/>

</div>

### Camera

**Camera** refers to the virtual framing of the screen. **Webcam** is where physical cameras, virtual devices and extracted regions are configured. **Show expert camera controls** reveals additional modes and motion parameters.

<div align="center">

<img src="forreadme/16.jpg" alt="Expert camera modes, motion parameters, display switching and application rules" width="600"/>

</div>

| Camera mode | What it follows |
| --- | --- |
| **Smart** | Uses the active context and, where enabled, pointer motion to choose a target. |
| **Window Focus** | Frames the active application window, with padding around its edges. |
| **Cursor Follow** | Moves the viewport with the pointer, taking the dead zone and motion rules into account. |
| **Click Focus** | Moves the target to clicks, which requires Input Monitoring. |
| **Region Focus** | Uses an area defined by relative left, top, width and height values on the selected display. |
| **Full Screen** | Keeps the full display framing. |
| **Manual** | Holds a chosen position and zoom. |

- **Framing** includes fallback, minimum and maximum zoom, horizontal and vertical focus, and window padding. **Reduce camera motion** switches between targets instantly. The macOS **Reduce Motion** setting is also honored. Specific window has its own placement controls in Appearance.
- **Animation model** offers Linear, Ease In, Ease Out, Ease In Out, Spring, Critically Damped Spring and Custom Curve. General sliders cover duration, movement and zoom speed, acceleration, deceleration, maximum velocity and sensitivity.
- The spring options expose stiffness and, where applicable, damping and overshoot. Custom Curve exposes two X/Y control points. Expert controls also include separate pan and zoom smoothing.
- **Dead zone** sets the space in which small movements do not move the framing. Its shape can be rectangular or elliptical, with horizontal and vertical offsets. Hysteresis and movement debounce reduce jitter. Look-ahead duration and its limit control how far the camera anticipates motion.
- **Long-distance transition** offers a direct smooth move, travel through an overview, zoom out and in, an instant cut or a custom midpoint. Depending on the mode, set transition duration and midpoint zoom.
- **Multi-monitor director** selects the base display or follows the cursor, active application, or active window first and then the cursor. It also reports the switching state. **All monitors as one canvas** in Capture uses a combined canvas instead of switching one display feed at a time.
- **Application rules** match an app by bundle identifier. Rules can be enabled or deleted and can override camera behavior, maximum zoom, fallback zoom and window padding. Values without an override are inherited from the profile.

### Appearance

**Appearance** defines the scene background, the presentation of isolated windows, the final frame corners and the appearance of the cursor and click effects. The app's own light or dark theme is configured in **General**.

<div align="center">

<img src="forreadme/17.jpg" alt="Background, window finishing, frame corners and cursor effects" width="600"/>

</div>

- **Background** accepts a still image, GIF or video. Choose, replace or remove the media, or use **Restore Screen Motion background** to return to the standard gradient. Color swatches control the solid or gradient background, and **Gradient angle** sets its direction. The blue, violet and lilac animation is enabled by default for the standard gradient and can be disabled.
- For an isolated window, adjust its **scale**, **horizontal and vertical placement**, **margin** and **opacity**. In screen mode, **Highlight active window** adds focus styling. **Window corner radius**, **Window shadow** and **Border** control the finish where applicable.
- **Round output corners** rounds all four corners of the composed frame, with a radius control and black outside the curve. It is off by default and affects the preview, recording and OBS image.
- **Cursor → Display mode** supports Native, Smooth, Custom and Hidden. The custom styles are dot, ring, crosshair and an image selected from disk. Virtual cursor settings include size, smoothing, responsiveness, color, shadow and highlight.
- **Click effects** include a ring, ripple, virtual cursor scaling, highlight, and emphasis on double and right clicks. Adjust duration, radius and color. When permission is missing, **Enable click effects…** requests macOS Input Monitoring. Click locations are processed locally.

### Privacy

**Privacy** combines access checks, window masks, blur intensity and media covers. Individual controls apply either to a particular layer or to the complete picture.

<div align="center">

<img src="forreadme/18.jpg" alt="Screen access, per-window controls, blur strength and media covers" width="600"/>

</div>

- **Screen capture access** shows whether the app has full screen recording permission. **Recheck**, **Open Settings**, **Grant full access…**, **Restart app** and **Choose source** are available as appropriate for the current state.
- **Exclude Screen Motion Lab windows from capture** removes the app's own windows from the applicable screen captures. Leave it off when demonstrating the interface itself. Including the preview window in the captured display can produce a recursive image.
- Under **Windows on screen**, use **Refresh** to update the list. **Blur** marks a window for the selected-windows blur mode. **Private** applies an opaque mask. Applications in **Always blur applications** have their blur enforced separately.
- If a private mask becomes unavailable, the app hides the affected output until the window returns or the stale rule is removed. A **Remove privacy rule** action appears for an unavailable private window.
- **Screen blur** sets the radius up to 512. **Webcam blur** sets the strength from 1 to 100 percent. Blur intensity applies when the corresponding blur action or mode is active. Use a privacy mask or cover to fully conceal sensitive content.
- **Privacy covers** has three independently assignable targets. **Screen only** covers the screen layer, **Cameras only** covers the camera layers, and **Entire output** covers the full composition including overlays. Each accepts an image, GIF or video. **Use black** clears the media for that target. Missing media also results in black.
- **Configure cover hotkeys** opens the shortcut editor. **Hide output** enables the emergency shield and can stop Syphon or release the managed OBS camera. After choosing **Show output**, re-enable the destination if its publication is off.
- Covers and blur operate on the picture. Use **Stop output** to stop both the composed video and its managed broadcast audio. An independently added OBS microphone is controlled in OBS.

### Hotkeys

**Hotkeys** registers global shortcuts that work when another application is frontmost. Click the shortcut field and press a combination, use the per-action switch to enable it, or assign one of the extended keys through the keyboard menu. **Restore defaults** restores the default assignments and switches.

<div align="center">

<img src="forreadme/19.jpg" alt="Global hotkey editor with enable switches, key fields and registration status" width="600"/>

</div>

Most default shortcuts use **⌃ Control + ⌥ Option + ⌘ Command**. With an external control deck, assign the same key combination in the deck's software and in Screen Motion Lab. **F13–F20** can also be used by themselves. **Active**, **Off**, **Conflict** and **Unavailable** report registration state. For a conflict, choose a different combination.

| Actions | Default keys and effect |
| --- | --- |
| Start capture / Stop capture | **G / S** with the standard modifiers. Start or fully stop capture output. |
| Pause / Resume automatic camera | **C / V**. Suspend or resume automatic movement. |
| Lock / Unlock camera position | **L / U**. Hold or release the current framing. |
| Zoom in / Zoom out | **= / -**. Adjust magnification. |
| Show full frame / Focus active window | **F / W**. Switch to the whole frame or bring the active window into focus. |
| Toggle automatic camera / Reset camera position | **M / R**. Switch automatic framing or reset the camera position. |
| Next profile / Previous profile | **→ / ←**. Cycle through saved profiles. |
| Emergency privacy shield / Freeze or resume frame | **P / Space**. Hide output immediately or hold and release the video frame. |
| Toggle all monitors canvas / Toggle cursor following | **D / T**. Switch the multi-monitor canvas or pointer-based framing. |
| Toggle background blur / Toggle entire frame blur | **B / E**. Switch background blur or blur the entire screen layer. |
| Toggle webcam / Toggle webcam blur | **. / ,**. Switch the main webcam or its blur. |
| Toggle screen / camera / full output cover | **1 / 2 / 3**. Disabled by default. |
| Save replay clip | **H**. Disabled by default. The replay buffer must also be enabled. |
| Listen to microphone / Mute broadcast microphone / Mute broadcast app audio | **F16 / F17 / F18**, without modifiers. Disabled by default. |

The standard modifiers apply to the listed character and arrow keys unless otherwise noted. The **Freeze / resume frame** shortcut holds the video used by all destinations. **Pause preview** in Capture only pauses local drawing.

### Screen Deck

**Screen Deck** is a floating control panel for the same actions used by global shortcuts. Select which buttons are shown, reorder them, and use **Open Screen Deck** to open the panel. **Restore defaults** restores the original selection and order.

<div align="center">

<img src="forreadme/20.jpg" alt="Screen Deck button selection, order and pin settings" width="600"/>

</div>

The panel can be wide, narrow or very compact. Buttons wrap into the available width and can be reached by scrolling when necessary. Use the pin in the panel or **Always on top** in settings to keep it above other windows.

<div align="center">

<img src="forreadme/21.jpg" alt="Screen Deck in a horizontal layout" width="300"/>
<img src="forreadme/22.jpg" alt="Screen Deck in a narrow vertical layout" width="91"/>

</div>

Toggle buttons reflect the underlying state, such as microphone mute, blur, camera visibility or freeze. Commands such as **Save replay clip** run once per click. Unavailable actions are disabled, for example when a managed microphone or replay buffer is unavailable.

### Performance

**Performance** separates the rate at which the source arrives from the rate at which the finished composition is rendered. This makes it possible to adjust capture, preview and output independently.

<div align="center">

<img src="forreadme/23.jpg" alt="Performance metrics, capture limit, preview quality and thermal settings" width="600"/>

</div>

- **Capture FPS**, **Source size** and **Queue** describe the incoming feed. The queue favors the latest frame. **Output FPS**, **Render skips** and **Frame latency** describe output and rendering.
- **App CPU** and **App memory** show process measurements. **Live Checks** adds overall CPU load and recent skips.
- **Performance profile** offers Efficiency, Balanced and Quality. **Maximum capture dimension** limits the source's long side to 1920, 2560, 3840, 5120 or 6144 pixels. Final video resolution is selected independently in **Output**.
- **Preview frame rate** offers 15, 24, 30, 60 and 120 FPS. **Preview quality** offers Standard and Sharper text. Both settings affect preview drawing, while OBS receives the configured composition.
- **Adapt quality to thermal state** lets the renderer reduce work when the Mac heats up. **Mac thermal state** reports the current state. For sustained overload, a smaller capture limit or a lower output rate reduces the amount of work per second.

### Diagnostics

**Diagnostics** records events such as capture changes, permissions, sleep and wake, retries and destination failures. Entries contain timestamps and diagnostic details. The log stores event metadata only.

<div align="center">

<img src="forreadme/24.jpg" alt="Local diagnostic log with recent events and JSON export" width="600"/>

</div>

The in-memory log keeps up to 300 recent entries. **Clear** empties the list. **Export JSON…** saves a copy to a chosen location for troubleshooting. Review the exported details before attaching them to a public report.

### General

**General** configures replay, the missing-source placeholder, window and Dock behavior, startup and the app theme.

<div align="center">

<img src="forreadme/25.jpg" alt="Replay, missing source, Dock, login, launch and interface settings" width="600"/>

</div>

- **Replay clips** is off by default. Turn on **Keep a replay buffer**, set **Clip length** from 1 to 15 minutes, then start capture. The segment buffer uses the recording audio selections in **Output**. **Save clip** saves the recent composition as MP4 to `~/Movies/Screen Motion Lab Clips`. It can also be triggered by hotkey or Screen Deck. **Reveal clip** opens its location in Finder.
- **Missing source** preserves the position and shape of an unavailable source and shows a loading placeholder while it reconnects. Use **Choose photo, GIF or video…** to customize the placeholder and **Use default** to restore it. An explicit **Stop output** uses black instead of the reconnecting placeholder.
- **Hide Dock icon when closing the main window** is off by default. With it off, the red close button minimizes the window to the Dock. With it on, the app stays running, hides its Dock icon and can be reopened from the Screen Motion Lab menu bar icon.
- **Open Screen Motion Lab when I sign in** registers the app as a macOS Login Item. **Open Login Items Settings** opens the corresponding macOS settings.
- **Automatically start capture when the app opens** is enabled by default and is independent of launch at login. The last source is restored when available. If the system no longer offers it, the app can open the source picker. The Syphon startup preference is configured separately.
- **Interface theme** offers System, Light and Dark. It applies to the app and its auxiliary windows.

### Menu bar controls

The Screen Motion Lab icon in the macOS menu bar opens controls for starting and stopping capture, changing the source, pausing camera motion, freezing the frame, activating the privacy shield, locking camera position and returning to the full frame. The panel also switches profiles and opens Screen Deck, shows or hides Live Preview, restores the main window, and quits the application.

## Connecting the picture to OBS Studio

Video and audio are configured as separate sources. The walkthrough below adds the live Screen Motion Lab picture to OBS. Instructions for the two audio routes follow it.

### 1. Open the destination scene

In Screen Motion Lab, start capture and enable **Output → Publish to Syphon**. In OBS Studio, select the scene that should receive the live picture and use the **+** button in **Sources**.

<div align="center">

<img src="forreadme/26.jpg" alt="OBS Studio with an empty scene ready for a new source" width="600"/>

</div>

### 2. Add Syphon Client

Choose **Syphon Client** and create a new source. An existing Screen Motion Lab Syphon Client can also be added to another scene.

<div align="center">

<img src="forreadme/27.jpg" alt="Syphon Client selected in the OBS Add Source dialog" width="600"/>

</div>

### 3. Select the Screen Motion Lab server

In the Syphon source properties, open **Source** and choose the entry for **Screen Motion Lab**, which may be shown as **[ScreenMotionLab] Screen Motion Lab**.

<div align="center">

<img src="forreadme/28.jpg" alt="Screen Motion Lab selected from the Syphon source list" width="600"/>

</div>

### 4. Verify the incoming picture

Confirm the preview in the source properties and select **OK**. If needed, use **Transform → Fit to Screen** in OBS to fit the source to the OBS canvas.

<div align="center">

<img src="forreadme/29.jpg" alt="Live composition visible in the Syphon Client properties" width="600"/>

</div>

### 5. Check the scene and audio meters

Verify the composition in the OBS scene. With managed audio enabled, **Screen Motion Lab System Audio** and **Screen Motion Lab Microphone** appear as separate mixer channels when both are configured. Then use OBS controls for recording or streaming.

<div align="center">

<img src="forreadme/30.jpg" alt="Finished Screen Motion Lab composition and its audio channels in OBS" width="600"/>

</div>

- **Managed audio.** Enable **Send computer audio to OBS**, connect WebSocket, choose the scene under **Inspect scene**, and use the **Audio** controls to configure the microphone. If a scene was selected after the initial setup, **Repair audio** applies the current configuration to that scene.
- **Direct audio.** Leave the WebSocket server off if only manual setup is needed. Add **Audio Input Capture** and select the local system audio device named in **Audio**. Add the desired microphone in OBS and handle gain, mute and mono in the OBS mixer. Use only one active source per device to avoid doubling the signal.

### Troubleshooting

| Symptom | What to check |
| --- | --- |
| No Screen Motion Lab entry in Syphon Client | Check publication in **Output** and client status in **Integrations → Syphon output**. Keep OBS on the same Mac. Use **Restart server** and reopen the source properties if the list has not refreshed. |
| OBS shows black or the app is waiting for frames | Confirm that capture is active and the desired source is available. Check the emergency shield, privacy status and covers. If **Stop output** was used, start capture again. |
| WebSocket cannot connect | Check that OBS and its WebSocket server are running, that the host and port match, that the password is current and that WS or WSS matches the endpoint. Syphon video can be used while troubleshooting the control connection. |
| Microphone works but computer audio is silent | Check **Send computer audio to OBS**, playback on the Mac, **Mute app audio** and the two audio meters. Try **Repair audio** if the local meter stays silent. If only the OBS meter is silent, verify that OBS selected the current local audio device and that the source is active in the intended scene. |
| Microphone is audible in one ear | Use **Mono monitoring** when listening locally, or **Broadcast channels → Mono** for managed OBS audio. An OBS microphone added manually can use **Downmix to Mono** in the OBS advanced audio properties. |
| The app requests permission after an update or rebuild | Open **Advanced settings → Privacy**, use **Recheck** and **Restart app** when offered, and select a capture source again. Verify that the intended copy of the app is open. |
| Frame skips increase | Check **Live Checks** and **Performance**. Try a lower capture dimension or FPS, or pause local preview to reduce display work. For repeat failures, export the event log from **Diagnostics**. |

## Local files, source build and license

- Scene profiles are stored in `~/Library/Application Support/Screen Motion Lab/profiles.json`. The application preferences are managed by macOS. Back up profiles through the toolbar's **Export profiles…** command.
- Profile exports reference media through bookmarks. When moving a profile to another Mac, provide the media files and reselect them if needed. OBS credentials are handled separately through Keychain.
- Recordings are saved to the location chosen in the save dialog. Replay exports go to `~/Movies/Screen Motion Lab Clips`. The diagnostics export location is selected when saving JSON.
- The repository is distributed under [Apache License 2.0](LICENSE). The bundled [Syphon framework](ThirdParty/Syphon-Framework-main) and the [Sparkle dependency](https://github.com/sparkle-project/Sparkle) retain their own licenses.

### Building locally

Use Xcode with its command-line tools and the Metal compiler installed on an Apple silicon Mac. Run the local build script from the repository root. It builds the bundled Syphon framework and writes the current ad-hoc signed application, ZIP archive and SHA-256 file under `build/Local`. This build uses no Developer ID certificate or notarization.

```bash
./scripts/build-local.sh
cd build/Local
shasum -a 256 -c ScreenMotionLab-macOS-arm64.zip.sha256
```

The [release packaging script](scripts/package-release.sh) is for maintainers with a Developer ID certificate, a team identity and notarization credentials. It validates the signatures of the app, embedded camera extension and Syphon framework, then creates and notarizes a DMG. The release script sets the HTTPS Sparkle feed and public verification key when packaging. The project includes update-feed tooling, and GitHub Releases is the place to check for published packages.

### Repository structure

| Path | Responsibility |
| --- | --- |
| [App/](App) | AppKit lifecycle, SwiftUI entry point, capture orchestration, profiles, hotkeys and scene configuration. |
| [UI/](UI) | Main workspace, preview, Live Checks, Screen Deck and settings editors. |
| [Capture/](Capture) | ScreenCaptureKit streams, window catalog, source frames and camera and web overlay sources. |
| [Rendering/](Rendering) | Camera motion, viewport geometry, Metal composition, shaders and preview drawing. |
| [Output/](Output) | OBS control, Syphon, system audio, microphone monitoring, recording, replay and native camera publishing. |
| [CameraExtension/](CameraExtension) | Core Media I/O device provider, input sink and camera source stream. |
| [scripts/](scripts) | Local build and release packaging, icon generation and update feed tooling. |

## Architecture diagrams

### Complete system and external integrations

The overview shows the connection between system services, the Screen Motion Lab process and its consumers. The video path and the OBS control and audio paths remain distinct.

```mermaid
flowchart TB
    subgraph OS["macOS services"]
        PICK["System sharing picker<br/>and privacy permissions"]
        DESK["Displays and application<br/>windows"]
        EVENTS["Frontmost window, cursor<br/>and input events"]
        DEVICES["Physical and virtual<br/>cameras"]
        PLAYBACK["System and application<br/>playback"]
        MIC["Selected microphone"]
        KEYCHAIN["macOS Keychain"]
        LIFECYCLE["Login item, sleep, wake<br/>and thermal state"]
    end
    subgraph LAB["Screen Motion Lab"]
        direction TB
        UI["SwiftUI workspace, menu<br/>bar, hotkeys and Screen<br/>Deck"]
        MODEL["AppModel and capture<br/>lifecycle"]
        STORE["Profile store and<br/>application preferences"]
        CHECKS["Live Checks, metrics and<br/>local event log"]
        FILTER["Capture and source<br/>selection"]
        CATALOG["Window catalog and<br/>privacy masks"]
        CAMERA["CameraDirector and<br/>viewport target"]
        FRAMES["Latest screen frame and<br/>source geometry"]
        OVERLAYS["Camera and window region<br/>frames"]
        WEBKIT["WebKit widget snapshots"]
        MEDIA["Backgrounds, fallback<br/>media and privacy covers"]
        GPU["SceneRenderEngine and<br/>Metal shaders"]
        OUTPUT["Composed frame buffer"]
        PREVIEW["Main and detached Metal<br/>previews"]
        WRITER["MP4 recorder and<br/>segmented replay"]
        SERVER["Local Syphon server"]
        BRIDGE["Core Audio process tap<br/>and aggregate device"]
        WS["Authenticated OBS<br/>WebSocket client"]
        MONITOR["Local microphone monitor"]
        CMIO["Native camera publisher"]
    end
    subgraph DEST["Destinations"]
        FILES["Saved recordings and<br/>replay clips"]
        PHONES["Selected headphones or<br/>speakers"]
        EXT["Core Media I/O camera<br/>extension"]
        CALL["Video-call and camera<br/>applications"]
        PLATFORM["Broadcast platform or<br/>OBS recording"]
        subgraph OBS["OBS Studio"]
            CLIENT["Syphon Client"]
            MIX["System audio and<br/>microphone mixer inputs"]
            CONTROL["OBS WebSocket server"]
            PROGRAM["OBS scene and Program<br/>output"]
            OBSCAM["OBS Virtual Camera"]
        end
    end
    WIDGETS["HTTPS or local HTTP<br/>widget providers"]
    UI --> MODEL
    MODEL <--> STORE
    MODEL --> CHECKS
    CHECKS --> UI
    PICK --> FILTER
    DESK --> FILTER
    DESK --> CATALOG
    EVENTS --> CAMERA
    LIFECYCLE --> MODEL
    MODEL --> FILTER
    MODEL --> CAMERA
    MODEL --> MEDIA
    FILTER --> FRAMES
    FILTER -->|Recording audio| WRITER
    CATALOG --> CAMERA
    CATALOG --> GPU
    DEVICES --> OVERLAYS
    DESK --> OVERLAYS
    WIDGETS --> WEBKIT
    FRAMES --> GPU
    OVERLAYS --> GPU
    WEBKIT --> GPU
    CAMERA --> GPU
    MEDIA --> GPU
    GPU --> OUTPUT
    OUTPUT --> PREVIEW
    OUTPUT --> WRITER
    WRITER --> FILES
    GPU --> SERVER
    OUTPUT --> CMIO --> EXT --> CALL
    SERVER --> CLIENT --> PROGRAM
    PLAYBACK --> BRIDGE --> MIX
    MIC --> MIX --> PROGRAM
    MIC --> MONITOR --> PHONES
    KEYCHAIN <--> WS
    MODEL --> WS
    WS <--> CONTROL
    CONTROL -.-> PROGRAM
    CONTROL -.-> MIX
    CONTROL -.-> OBSCAM
    PROGRAM --> PLATFORM
    PROGRAM --> OBSCAM --> CALL
    BRIDGE --> CHECKS
    GPU --> CHECKS
    WS --> CHECKS
```

### Application lifecycle, configuration and recovery

```mermaid
flowchart TB
    START["Open application or launch at login"]
    APP["SwiftUI and AppKit lifecycle"]
    SETUP{"First launch?"}
    WIZARD["Welcome, permissions and source selection"]
    LOAD["Load selected profile and startup preferences"]
    PROFILE["Normalize scene and apply configuration"]
    EDIT["Profile edits, presets, merge or replace import"]
    DISK["Save JSON locally"]
    AUTO{"Automatic capture requested?"}
    RESTORE["Resolve last display or window"]
    PICK["System source picker or manual fallback"]
    IDLE["Wait for capture selection"]
    LIVE["Live capture and destination updates"]
    LOST["Missing source, sleep or transient failure"]
    RETRY["Placeholder and bounded recovery attempts"]
    RECHECK["Permission checks on activation and wake"]
    STOP["Explicit Stop output"]
    QUIET["Black video and managed broadcast audio muted"]
    CLOSE["Close main window"]
    DOCK["Minimize to Dock or keep menu bar presence"]
    EVENTS["State, performance metrics and diagnostics"]
    START --> APP --> SETUP
    SETUP -->|Yes| WIZARD --> LOAD
    SETUP -->|No| LOAD
    LOAD --> PROFILE --> AUTO
    EDIT --> PROFILE --> DISK
    AUTO -->|Yes| RESTORE
    AUTO -->|No| IDLE
    RESTORE -->|Available| LIVE
    RESTORE -->|Unavailable| PICK
    IDLE --> PICK --> LIVE
    LIVE --> EVENTS
    LIVE --> LOST --> RETRY --> RECHECK
    RECHECK -->|Recovered| LIVE
    RECHECK -->|Access or source required| PICK
    LIVE --> STOP --> QUIET --> IDLE
    CLOSE --> DOCK
    DOCK -.-> APP
```

### Display geometry, framing, sources and Metal composition

```mermaid
flowchart TB
    TARGET["Screen, active app, specific window or webcam only"]
    FILTER["ScreenCaptureKit content filter or full camera source"]
    DISPLAY["Display geometry, source content rect and scale"]
    ALL["All-monitor canvas with uncovered areas and missing tiles"]
    WINDOW["Verified isolated window and source bounds"]
    BASE["Latest base frame"]
    FOCUS["Window, cursor, click, area or manual focus target"]
    CAMERA["CameraDirector motion and fitting"]
    MASKS["Normalized blur, always-blur and opaque window masks"]
    EFFECTS["Gaussian blur passes and base frame shading"]
    BACK["Scene background and missing-source visuals"]
    WEBCAM["Camera and shared window capture sources"]
    CROPS["Independent regions, crop, zoom and layer blur"]
    LAYOUT["Adaptive camera placement and shape masks"]
    WEB["WebKit snapshots with fixed output rectangles"]
    CURSOR["Native or rendered pointer and click effects"]
    COMPOSE["Compose base, overlays and final frame treatment"]
    SAFE["Apply stop, emergency privacy and visual cover rules"]
    RESULT["Color-managed output and destination texture"]
    TARGET --> FILTER
    FILTER --> DISPLAY
    DISPLAY --> ALL --> BASE
    DISPLAY --> WINDOW --> BASE
    DISPLAY --> BASE
    BASE --> EFFECTS
    DISPLAY --> FOCUS --> CAMERA --> EFFECTS
    DISPLAY --> MASKS --> EFFECTS
    BACK --> EFFECTS
    WEBCAM --> CROPS --> LAYOUT --> COMPOSE
    CAMERA -.-> LAYOUT
    WEB --> COMPOSE
    CURSOR --> EFFECTS
    EFFECTS --> COMPOSE --> SAFE --> RESULT
```

### OBS video, managed audio and controls

```mermaid
flowchart TB
    FRAME["Composed Screen Motion Lab frames"]
    SYPHON["Local Syphon server"]
    CLIENT["OBS Syphon Client"]
    MIC["Physical microphone or system default"]
    APPS["System and application playback"]
    TAP["Core Audio tap excluding feedback sources"]
    DEVICE["Published virtual audio device"]
    METER["Local signal meter and audio recovery"]
    SYSINPUT["Screen Motion Lab System Audio"]
    MICINPUT["Screen Motion Lab Microphone"]
    SOCKET["OBS WebSocket with authentication"]
    ORCH["Screen Motion Lab control actions"]
    SCENE["Inspected OBS scene and scene item switches"]
    PROGRAM["OBS Program and audio mixer"]
    PUB["Stream or OBS recording"]
    VIRTUAL["OBS Virtual Camera"]
    STOP["Stop output"]
    SILENCE["Silent local tap and managed microphone mute"]
    FRAME --> SYPHON --> CLIENT --> PROGRAM
    APPS --> TAP --> DEVICE --> SYSINPUT --> PROGRAM
    DEVICE --> METER
    MIC --> MICINPUT --> PROGRAM
    ORCH <--> SOCKET
    SOCKET -.->|Configure the input and its gain| SYSINPUT
    SOCKET -.->|Channel mode, gain and mute| MICINPUT
    SOCKET -.-> SCENE --> PROGRAM
    SOCKET -.-> VIRTUAL
    PROGRAM --> PUB
    PROGRAM --> VIRTUAL
    STOP -->|Black frame| SYPHON
    STOP --> SILENCE
    SILENCE --> TAP
    SILENCE --> SOCKET
```

### Local preview, recording, replay and native camera

```mermaid
flowchart TB
    FRAME["Color-managed composed frame buffer"]
    PREVIEW["MetalPreviewView and independent refresh limit"]
    PAUSE["Pause preview"]
    MAIN["Capture preview and detached video window"]
    SAMPLE["Selected ScreenCaptureKit audio samples"]
    ENCODER["AVFoundation recording writer"]
    TRACKS["Video, system audio and separate microphone track as enabled"]
    MP4["Finalized recording MP4"]
    BUFFER["Rolling segment files and clip length limit"]
    CLIP["Export recent segments as replay MP4"]
    FORMAT["Convert to fixed SDR camera format"]
    INPUT["Core Media I/O input sink"]
    EXT["Approved camera system extension"]
    DEVICE["Screen Motion Lab Camera"]
    CALL["Video-call client"]
    FRAME --> PREVIEW --> MAIN
    PAUSE -.-> PREVIEW
    FRAME --> ENCODER
    SAMPLE --> ENCODER
    ENCODER --> TRACKS --> MP4
    TRACKS --> BUFFER --> CLIP
    FRAME --> FORMAT --> INPUT --> EXT --> DEVICE --> CALL
```
