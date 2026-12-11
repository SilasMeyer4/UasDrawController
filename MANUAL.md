# UasDrawController User Manual

> **Disclaimer:** This application was **AI-generated** and is currently **in development**. It is **not intended for general use** at this time. Use at your own risk.

This manual describes how to run, configure and use the UasDrawController application to control the [UasDraw](https://github.com/SilasMeyer4/uas-draw) ROS 2 system via rosbridge.

---

## 1. Getting Started

### 1.1 Running on Linux

Use the provided helper script (added globally to `~/bin`):

```bash
UasDrawController start        # Debug mode with hot reload
UasDrawController run-release  # Build release and run
UasDrawController build        # Build release only
./build/linux/x64/release/bundle/uasdraw  # Run release directly
```

### 1.2 Running on Android

1. Enable USB debugging on your Android device
2. Connect via USB
3. Open Android Studio → `File → Open` → `/home/silas/ros2_workspace/UasDraw/UasDrawControllerApp/`
4. Select your device and press ▶ Run
5. Or via CLI: `flutter devices && flutter run -d <device-id>`

### 1.3 Mock Mode (No ROS Required)

The app includes a built-in simulation backend (`MockTransport`). Use the **"Mock (Simulation)"** profile in the Connect screen to test the UI without a running ROS system. This is ideal for development and familiarization.

---

## 2. Main Screens

The bottom navigation includes **Connect**, **Diagnostics**, **Drawing**, **Flight**, **Logs**, and **About**.

### 2.1 Connect

**Purpose:** Manage connection profiles and connect to your ROS 2 system.

- **Mock (Simulation)** — Offline demo with synthetic telemetry and mock rosbridge responses
- **SITL / Workstation** — Defaults to `ws://localhost:9090` (for running rosbridge on your PC/container)
- **Drone (LAN)** — Defaults to `ws://192.168.1.10:9090` (adjust to your Raspberry Pi's IP address)

**How to connect:**
1. Select the desired profile by tapping it
2. The app will attempt to connect to rosbridge on port `9090`
3. Connection status is indicated by a green link icon next to the active profile
4. If connection fails, an error message is shown below the list

**Notes:**
- The app expects `rosbridge_websocket` to be running on the target host (port 9090)
- Cleartext WebSocket (`ws://`) is permitted on Android for LAN addresses (configured via `network_security_config.xml`)
- All ROS names are configurable via bindings (not hardcoded)
- For `ros2 launch uas_draw_launch uas_sim.launch.py`, select the **mavros**
  binding preset. Existing profiles keep their saved preset; edit and reconnect
  if they still target the absent `/UasDraw/*` flight wrapper. See the README
  for the workspace launch/build commands.
- Unexpected socket closure shows its reason and a **Reconnect** button on
  every tab. Reconnection is manual; commands are never replayed automatically.

### 2.2 Diagnostics

**Purpose:** Inspect the live ROS graph and view available nodes/topics/services.

**What you see:**
- **Connected/Profile** — Current connection state and active profile
- **Counters** — Number of nodes, topics, and services discovered via `rosapi`
- **Nodes** — List of all running ROS 2 nodes
- **Topics** — List of published topics with their names
- **Services** — List of available services

**Usage:**
- Refreshes after connecting and every five seconds, including late-starting nodes
- Use this screen to verify that `rosapi`, `rosbridge_websocket`, your UasDraw nodes, and (if present) MAVROS are all discoverable
- If expected services like `/UasDraw/arm` or `/uas_draw/load_gcode_content` are missing, they will also be missing from the other screens (capability discovery disables unavailable features)

### 2.3 Drawing

**Purpose:** Upload G-code files for drawing, and monitor live drawing data.

**Workflow:**
1. Press **Load G-Code** and pick a `.gcode` file (Linux/Android file picker)
2. The app calls the service bound to *Load G-Code Content*
   (default `uas_draw_interfaces/srv/LoadGCodeContent`, request field `content: string`)
3. The response is `uas_draw_interfaces/Result` with an `operation_result` field;
   failures (for example empty G-code) are surfaced in the status line
4. The screen subscribes to *Draw Data*
   (default `uas_draw_interfaces/msg/MotionSegment` on
   `/uas_draw/data/processed`) and shows the target position, commanded speed,
   pen state, update count and timestamp

**Run control:** the **Start interpreting** button calls
`/uas_draw/interpreter/start_interpreting` (`std_srvs/srv/Trigger`) to make the
interpreter stream the loaded G-code. **Pause**, **Resume** and **Cancel
drawing** call their matching `/uas_draw/*` services. Every control is disabled
when capability discovery cannot find its service.

The start button is at the top of the Drawing tab. It does not arm the vehicle
or enter Offboard. A rejected start (e.g. no valid G-code loaded) is shown as a
failure. Pause/resume/cancel are not implemented by the current workspace;
do not treat them as available safety controls. Switching flight modes does
not clear queued drawing commands.

**Live canvas:** the Drawing tab also paints the wall from Gazebo's pen contact
stream. It subscribes to the *Pen Contact* binding (default `/pen/contact`,
`ros_gz_interfaces/msg/Contacts`), which `ros_gz_bridge` relays from the
Gazebo contact sensor. The card shows the current wall extents and a
**Dimensions** button. Set **Width (Y)**, **Height (Z)**, **Center Y** and
**Bottom Z** in metres to match the drawing wall in Gazebo; the preview aspect
ratio follows the wall size and existing strokes are remapped to the new
extents. The defaults are 4 m wide, 3 m high, centered on Y = 0 with the bottom
at Z = 0. The **Clear** button removes the local trace only; it does not clear
Gazebo or ROS. The trace is held in an app-level store, so it keeps recording
while you visit another tab and is still there when you return.

The **Load G-Code** button is disabled when capability discovery does not find
the service in the live graph, so you get "service not found" instead of a
timeout.

**Note:** the ROS side must actually register `/uas_draw/load_gcode_content` for
upload to work. The `gcode_interpreter` node registers it in the `uas_draw`
namespace.

### 2.4 Flight

**Purpose:** Manual teleoperation and vehicle control.

**Controls (implemented):**
- **Virtual joysticks** — Two spring-centred sticks in a QGroundControl-style
  layout, usable with touch or a mouse:
  - **Left stick:** up/down input vertically, yaw input horizontally.
  - **Right stick:** forward/back input vertically, sideways input horizontally.
  - Both sticks work together with two fingers.
    With a **mouse**, hold the **left button** and drag either stick; releasing
    the button centres that stick, even outside its pad. The cursor changes
    from grab to grabbing while held. A single mouse controls one stick at a time.
    Greyed-out sticks and a forbidden cursor mean input has not been enabled or
    a readiness condition is missing, not that a touchscreen is required.
  - With the **mavros preset**, request **Position** and wait for PX4 to report
    **POSCTL**, then press **Enable joystick control** and confirm. Before enabling,
    the app requires the correct MAVROS topic, a ROS subscriber, a connected FCU,
    and recent PX4 status. No commands are sent just by opening the page.
    The link may be enabled while disarmed to provide centred input, but the
    movement controls stay locked until PX4 reports armed. Reported disarming
    disables the session again, so later re-arming cannot revive old stick input.
  - If PX4 needs a pilot signal before selecting Position, **Prepare joystick
    link (disarmed)** sends zero directional/yaw input and **minimum throttle**
    first. It is explicitly confirmed, the sticks stay disabled, and no arming or
    mode change is requested. Request Position yourself, then enable joystick
    control separately. Preparation ends on reported arming or Position mode.
  - MAVROS pilot input goes to `/mavros/manual_control/send`
    (`mavros_msgs/msg/ManualControl`). In Position it is sent at **20 Hz while
    enabled**, including when the sticks are centred. Releasing one stick centres
    only that stick. **Centre both sticks** does not disable the input stream.
  - Changing mode, disabling input, leaving Flight, backgrounding, stale PX4
    status (3 seconds), or losing the connection disables the session and resets
    the sticks. **Stopping the stream may trigger PX4's input-loss failsafe.** A
    neutral packet cannot be delivered over a lost connection. Re-enabling always
    requires explicit confirmation; there is no automatic takeover or reconnect.
  - UI inputs are normalized, not velocities. For MAVROS 2.16's send interface,
    `x=forward*1000`, `y=right*1000`, `r=yawRight*1000`, and `z=(up+1)*500`.
    Thus centred Position input has `z=500`, not zero; disarmed preparation uses
    `z=0`. Position-mode directions are vehicle-heading-relative, with PX4's own
    control settings determining motion. This app does not provide raw throttle
    flying in Manual/Stabilized/Acro or joystick movement in Offboard.
  - **PX4 configuration:** verify MAVLink pilot input is permitted by
    `COM_RC_IN_MODE`, no other controller owns the selected input source, and
    input-loss failsafes are appropriate. The app does **not** check or change
    those parameters. Discovering a ROS subscriber does not confirm PX4 acceptance.
  - The legacy **uasDraw** preset still publishes raw Joy while held, using axes
    `[forward, -right, up, yaw]`. It requires a separate wrapper/receiver that the
    standard workspace does not launch. Use **mavros** for the current launch.
    Old stock MAVROS joystick bindings migrate when the app reloads saved profiles;
    custom remaps and wrapper bindings are not overwritten.
- **Board Mode** — Manual, Stabilized, Altitude, Position, Acro, Offboard, Hold
  and Mission buttons. Each sends one `std_srvs/srv/Trigger` (UasDraw preset) or
  a `MAV_CMD_DO_SET_MODE` call (MAVROS preset) through its binding. Offboard is
  the mode that hands control to the companion computer.
- **Tooltips** — Hover over sticks, mode buttons or vehicle commands for an
  explanation of the action, requirements and limitations.
- **Vehicle Commands** — Arm, Land and RTL buttons, each mapped to a service
  call. Buttons are disabled when capability discovery cannot find the service.

> **Safety:** these buttons send immediately. There is **no hold-to-confirm
> interlock** in the current version. Do not use the app for arming until that
> interlock exists, and always keep a physical kill switch in reach.

**Telemetry:** the Flight tab subscribes to `/mavros/state` and shows the reported
PX4 mode, FCU connection and armed state. A service acknowledgement alone does
not confirm a mode change. Use **Position** or **Hold** to request leaving
Offboard. The ROS interpolator must provide the continuous Offboard setpoints;
the app's pilot-input stream is not that heartbeat.

**Safety Notes:**
- The app cannot guarantee control-link delivery. Verify PX4's pilot-input-loss
  behavior and keep an independent recovery/kill mechanism available.
- Never rely solely on the mobile app for critical failsafes — implement them on
  the drone/Pi

---

### 2.5 Logs and copying messages

- In **Logs**, use the copy icon beside a record to copy its full timestamp,
  severity, logger name, and message, including multiline details.
- The toolbar's **Copy filtered logs** button copies all buffered records
  matching the selected severity filter, including offscreen rows, oldest first.
  Select **All** first to copy all buffered logs. Copying does not clear the log.
- Connection, diagnostics, drawing, and flight errors/results have copy buttons
  too. Their text is selectable if you only want to copy part of a message.
- A brief confirmation appears after copying to the system clipboard.

## 3. Configuration

### 3.1 Connection Profiles

Profiles are stored persistently in the app's support directory. Defaults:
- **Mock (Simulation)**: `mock://local` (internal mock transport)
- **SITL / Workstation**: `ws://localhost:9090`
- **Drone (LAN)**: `ws://192.168.1.10:9090`

**Editing:** tap the overflow menu (⋮) on a profile card and choose **Edit** to
change the name, rosbridge URL, mock flag and bindings; **Remove** deletes it
(kept when it is the last profile). Long-pressing a card opens the editor too.
The `+` button in the app bar adds a new profile. Profiles and their binding
overrides survive restarts.

Only `ws://` and `wss://` URLs are accepted; anything else fails fast with a
clear error instead of opening a socket.

### 3.2 ROS Bindings

All logical actions map to configurable ROS names/types (see `lib/core/models/bindings.dart`). New real profiles use **mavros** for the current workspace. The optional **uasDraw** wrapper preset uses the following bindings:

| Action | Type | Default Name |
|---|---|---|
| Joystick | `sensor_msgs/msg/Joy` | `/UasDraw/joy` |
| Arm | `std_srvs/srv/Trigger` | `/UasDraw/arm` |
| Board modes | `std_srvs/srv/Trigger` | `/UasDraw/manual` … `/UasDraw/mission` |
| Land | `std_srvs/srv/Trigger` | `/UasDraw/land` |
| RTL | `std_srvs/srv/Trigger` | `/UasDraw/rtl` |
| Start Interpreting | `std_srvs/srv/Trigger` | `/uas_draw/interpreter/start_interpreting` |
| Load G-Code Content | `uas_draw_interfaces/srv/LoadGCodeContent` | `/uas_draw/load_gcode_content` |
| Draw Data | `uas_draw_interfaces/msg/MotionSegment` | `/uas_draw/data/processed` |
| Buffer Status | `uas_draw_interfaces/msg/BufferStatus` | `/uas_draw/processors_pipe/free_queue_capacity` |
| Pen Contact | `ros_gz_interfaces/msg/Contacts` | `/pen/contact` |
| Setpoint (Local) | `geometry_msgs/msg/PoseStamped` | `/mavros/setpoint_position/local` |
| Battery | `mavros_msgs/msg/BatteryState` | `/mavros/battery` |
| State | `mavros_msgs/msg/State` | `/mavros/state` |

Board modes are Manual, Stabilized, Altitude, Position, Acro, Offboard, Hold and
Mission, each under `/UasDraw/<mode>`.

**Presets:** switch a profile between **UasDraw** and **MAVROS (direct)** in the
profile editor. The direct preset uses the real MAVROS 2.x interfaces:

| Action | Service | Type | Notes |
|---|---|---|---|
| Arm | `/mavros/cmd/arming` | `mavros_msgs/srv/CommandBool` | `command: bool` |
| Land | `/mavros/cmd/land` | `mavros_msgs/srv/CommandTOL` | altitude in `command` |
| Board modes | `/mavros/cmd/command` | `mavros_msgs/srv/CommandLong` | `MAV_CMD_DO_SET_MODE` (176) |
| RTL | `/mavros/cmd/command` | `mavros_msgs/srv/CommandLong` | `MAV_CMD_DO_SET_MODE` (176) |

There is **no** `/mavros/set_mode` and **no** `/mavros/cmd/rtl`; mode changes go
through `MAV_CMD_DO_SET_MODE`. The preset fills in PX4 custom mode numbers
(MANUAL=1, ALTCTL=2, POSCTL=3, AUTO=4, ACRO=5, OFFBOARD=6, STABILIZED=7; AUTO
sub-modes LOITER=3, MISSION=4, RTL=5), which are firmware-specific — verify them
for your PX4 build before real use. The `/UasDraw/*` wrapper is the safer choice.

**Capability Discovery:** on connect the app queries `/rosapi/topics`,
`/rosapi/services` and `/rosapi/nodes`. If a binding's name is absent from the
graph, the matching UI controls are disabled rather than failing at call time.
Diagnostics lists every binding with its availability.

---

## 4. ROS Side Requirements

For full functionality, the UasDraw ROS system must provide:

| Requirement | Notes |
|---|---|
| `rosbridge_suite` installed | `sudo apt install ros-jazzy-rosbridge-suite`. Launch with `ros2 launch rosbridge_server rosbridge_websocket_launch.xml`, which also starts `rosapi`. |
| `/rosapi/*` services available | `/rosapi/topics`, `/rosapi/services`, `/rosapi/nodes`, `/rosapi/message_details`. These are the real names; there is no `/rosbridge/topics`. |
| `/uas_draw/data/processed` topic | `uas_draw_interfaces/msg/MotionSegment`, published by the processors node. The app reads `target_pos` (`geometry_msgs/Point`), `target_speed_in_ms`, and `pen_state.pen_state` (DOWN=1). |
| `/uas_draw/processors_pipe/free_queue_capacity` topic | `uas_draw_interfaces/msg/BufferStatus`; free slots in the processors → interpolator queue. Optional: the Drawing tab shows `--` when it is absent. |
| `/pen/contact` topic | `ros_gz_interfaces/msg/Contacts`, bridged from the Gazebo contact sensor with `ros_gz_bridge`. Required for the live canvas. Gazebo publishes the sensor under its scoped name, so the bridge remaps that name to `/pen/contact`. The simulation launch starts this bridge; for a manual Gazebo launch, see the README. |
| `/uas_draw/load_gcode_content` service | `uas_draw_interfaces/srv/LoadGCodeContent`, request `string content`, response `Result operation_result`. |
| `/uas_draw/interpreter/start_interpreting` service | `std_srvs/srv/Trigger`; starts streaming the loaded G-code. Served by the interpreter node in the `uas_draw` namespace. |
| (Optional) Teleop node | Subscribe to `sensor_msgs/msg/Joy`, publish position setpoints to MAVROS, expose `arm`, `manual` … `mission`, `land` and `rtl` as `std_srvs/srv/Trigger`. Implement a joystick timeout fail-safe server-side. |
| (Optional) MAVROS | `sudo apt install ros-jazzy-mavros ros-jazzy-mavros-msgs`, launch `mavros_node`. Provides `/mavros/battery`, `/mavros/state`, `/mavros/cmd/*`. |
| (Optional) MAVLink link | rosbridge does not talk MAVLink. You still need a MAVLink path between ROS and PX4. |

### Known workspace inconsistencies

These are unresolved in the ROS workspace and need fixing there:

- `uas_draw_interfaces/CMakeLists.txt` no longer generates `DrawPicture.action`
  (the `action/` directory is empty), but the app still binds
  `/uas_draw/draw_picture`.
- `draw_manager` exposes `cancel` as `/uas_draw/cancel`, while the app binds
  `/uas_draw/cancel_drawing`. `pause`, `resume`, `set_pen`, `set_home`,
  `set_origin` and `set_drawing_context` have no service implementation in the
  ROS source.

Until these are fixed, `Draw picture` and the pause/resume/cancel controls
cannot work end to end. See `PLAN.md` for the full checklist.

---

## 5. Troubleshooting

| Issue | Solution |
|---|---|
| Cannot connect to `ws://192.168.1.10:9090` on Android | Ensure phone and Pi are on the same Wi-Fi network. Cleartext is allowed, but some networks/firewalls block port 9090. Check `ufw`/iptables on the Pi. |
| App connects but services are missing | Verify `rosbridge_websocket` and `rosapi` are both running. `ros2 service list \| grep rosapi`. The UasDraw nodes may not be started yet. |
| Mock mode works but real connection fails | Test with `websocat ws://<pi>:9090` from another device to rule out network/firewall issues. |
| "ws://" URL error | Only `ws://` and `wss://` are supported. `http://` is rejected before connecting. |
| Connect hangs | rosbridge accepts the WebSocket but the ROS graph never answers; confirm `rosapi` is running. The connection has a timeout, so it should fail rather than hang. |
| Load G-Code is greyed out | Capability discovery did not find the bound service. Check `ros2 service list` for `/uas_draw/load_gcode_content`. |
| Live canvas is empty or says "no topic" | Check that Gazebo is publishing the scoped sensor topic: `gz topic -l \| grep pen_contact`. Make sure the `ros_gz_bridge` contact bridge remaps that scoped topic to `/pen/contact`, then confirm with `ros2 topic echo /pen/contact --once`. Contacts only arrive while the pen touches the wall. |
| Joystick feels laggy | Reduce Wi-Fi congestion, prefer 5 GHz if available. The app publishes Joy at 20 Hz while touched; network latency is expected. |
| Android APK won't install (sideload) | Enable "Install unknown apps" for your file manager/app installer. |

---

## 6. Development Notes

- **Versioning:** `pubspec.yaml` (semantic versioning). Tags `vX.Y.Z` trigger automated releases via GitHub Actions.
- **CI/CD:** On push/PR → `flutter analyze` + `flutter test`. On tag → build Linux (`.tar.gz`) + Android (split APKs + AAB) and attach to GitHub Release.
- **Architecture:** Transport abstraction (`RosTransport`) with `WebSocketTransport`
  and `MockTransport`, rosbridge v2 protocol handling, minimal ROSDRV introspection
  parser, capability discovery via `/rosapi`.
- **Tests:** `flutter test` covers the client, transports, bindings/profiles and
  screens. Widget-test teardown uses `addTearDown`, because `testWidgets` runs the
  body in a `fake_async` zone where awaiting `disconnect()` would never complete.
- **Generated by AI:** This application was created with AI assistance as part of an exploratory/bachelor thesis workflow. It is in active development and not production-ready.

---

## 7. Support & Links

- **UasDraw ROS Repository:** [https://github.com/SilasMeyer4/uas-draw](https://github.com/SilasMeyer4/uas-draw) (private at the time of writing)
- **Controller Repository:** [https://github.com/SilasMeyer4/UasDrawController](https://github.com/SilasMeyer4/UasDrawController)
- **Releases:** [https://github.com/SilasMeyer4/UasDrawController/releases](https://github.com/SilasMeyer4/UasDrawController/releases)
- **ROS 2 rosbridge_suite:** [https://github.com/RobotWebTools/rosbridge_suite](https://github.com/RobotWebTools/rosbridge_suite)
