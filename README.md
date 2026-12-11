# UasDrawController

> **Disclaimer:** This application was **AI-generated** and is currently **in development**. It is **not intended for general use** at this time. Use at your own risk.

A Flutter-based mobile/desktop controller for the [UasDraw](https://github.com/SilasMeyer4/uas-draw) ROS 2 system. It provides remote control, G-code upload, telemetry and diagnostics over rosbridge WebSocket.

> Note: The [UasDraw](https://github.com/SilasMeyer4/uas-draw) repository is **private** at the moment.

## Features

- Cross-platform: Linux desktop + Android
- Connect to ROS 2 via `rosbridge_suite` (WebSocket)
- Named connection profiles with per-profile topic/service bindings
- Diagnostics: nodes, topics, services, and which bindings are actually present
- Drawing: G-code upload via service call (`/uas_draw/load_gcode_content`), start/pause/resume/cancel interpreter controls, live pen position, and a resizable wall canvas that draws the `/pen/contact` stream
- Flight: mouse/touch, QGroundControl-style joysticks connected through MAVROS for Position-mode pilot control, explicit enable/disable, hover tooltips, board-mode buttons, plus arm/land/RTL commands. Offboard remains reserved for drawing.
- Offline simulation (`MockTransport`) for development without ROS

## ROS 2 Setup

The controller speaks rosbridge, so it needs a running rosbridge server on the
drone/Pi. Default URL: `ws://<host>:9090`.

### 1. rosbridge_server

```bash
sudo apt update
sudo apt install ros-jazzy-rosbridge-suite

# Auto-start on boot:
sudo apt install ros-jazzy-ros2launch
```

```bash
ros2 launch rosbridge_server rosbridge_websocket_launch.xml
```

This also starts `rosapi`, which the app uses for introspection. Verify:

```bash
ros2 service list | grep rosapi
# /rosapi/topics
# /rosapi/services
# /rosapi/nodes
```

### 2. UasDraw workspace

Build and source the ROS workspace so the `/UasDraw/*` topics and services exist:

```bash
cd /home/silas/ros2_workspace/UasDraw/workspace
colcon build
source install/setup.bash
ros2 launch uas_draw_launch uas_sim.launch.py \
  px4_dir:=/home/silas/ros2_workspace/UasDraw/PX4-Autopilot
```

Run these commands inside the `ros2-jazzy` Distrobox. The existing
`uas_sim.launch.py` starts PX4/Gazebo and rosbridge in tmux, then
MAVROS and the drawing nodes. Do not also start a second rosbridge on port 9090.
The rosbridge shell must source `install/setup.bash` so it can import custom
`uas_draw_interfaces` types; the launch file now does this explicitly.

In the app, connect to `ws://localhost:9090` with the **mavros** binding preset.
New real connection profiles default to that preset. For an existing profile,
long-press it, select **mavros**, save, then reconnect. This launch stack does
not provide the `/UasDraw/*` flight-command wrapper. On Android use the ROS
computer's LAN address, not `localhost`.

For joystick flying, use **Flight → Request Position mode**, wait for reported
**POSCTL**, then **Enable joystick control** and confirm the input/failsafe
requirements. The link can send centred input while disarmed, but movement
controls unlock only after PX4 reports armed; arming is always a separate user
action. The app publishes `mavros_msgs/msg/ManualControl` to
`/mavros/manual_control/send`, not the old unused `/UasDraw/joy` topic. Stock
saved MAVROS bindings migrate on app restart; custom topics and wrapper
profiles are preserved. The app checks for a ROS subscriber before enabling.

If PX4 requires pilot input before accepting Position, **Prepare joystick link
(disarmed)** can first send zero directional/yaw input and **minimum throttle**
while the vehicle reports disarmed. The sticks remain disabled. Request
Position yourself, then enable joystick control separately. Preparation stops
if Position is confirmed, arming is reported, state becomes stale, or you leave
the page. It never arms or selects a flight mode.

While enabled in Position, releasing the mouse centres the sticks but keeps
sending centred pilot input at 20 Hz. This avoids treating every release as
pilot-input loss. Disable, changing mode, leaving Flight, backgrounding,
stale PX4 status (3 seconds), or losing the connection ends the session.
**Stopping this stream can trigger PX4's configured input-loss response.**
PX4 must accept MAVLink pilot input (`COM_RC_IN_MODE`); selection/priority and
input-loss failsafes remain your configuration. The app does not check or
change those parameters, and a ROS subscriber is not proof PX4 accepted input.
No automatic arming, takeoff, mode changes, or drawing-command cancellation occurs.

For the simulation workflow: upload G-code (or use the backend startup file),
select **Flight → Offboard**, check the reported **PX4 mode**, then press
**Drawing → Start interpreting**. **Position** or **Hold** requests a mode
outside Offboard. Mode switching does not cancel queued drawing commands.
The interpolator, not the app's joystick, supplies the Offboard setpoint stream;
PX4 can reject Offboard or leave it if that stream or required estimates fail.
Starting interpretation neither arms the vehicle nor changes its mode.

ROS discovery refreshes every five seconds to find late-starting nodes. If the
socket drops, the app shows the close code/reason and offers **Reconnect**;
it does not automatically reconnect or replay flight/drawing commands. A
successful service response is not proof of successful flight or drawing.

### 3. Gazebo pen contact bridge (simulation)

The Drawing tab paints its live canvas from the Gazebo contact sensor on
`/pen/contact` (`gz.msgs.Contacts`) bridged to
`ros_gz_interfaces/msg/Contacts`. `uas_sim.launch.py` starts this bridge
alongside the clock bridge; if you launch Gazebo separately, start it yourself. The
canvas uses editable wall dimensions so it can match resized draw areas in
simulation.

Gazebo publishes contact sensors on their scoped topic, not on the `<topic>`
element in the model SDF. Check the actual name with:

```bash
gz topic -l | grep pen_contact
# /world/uas_draw/model/uas_draw_0/link/pen_tip_link/sensor/pen_contact/contact
```

Bridge that topic and remap it to `/pen/contact`:

```bash
T=/world/uas_draw/model/uas_draw_0/link/pen_tip_link/sensor/pen_contact/contact
ros2 run ros_gz_bridge parameter_bridge \
  "$T@ros_gz_interfaces/msg/Contacts[gz.msgs.Contacts" \
  --ros-args -r "$T:=/pen/contact"
```

Verify the bridged topic before opening the app:

```bash
ros2 topic echo /pen/contact --once
```

### 4. MAVROS (only needed for the direct-MAVROS binding preset)

```bash
sudo apt install ros-jazzy-mavros ros-jazzy-mavros-msgs
ros2 launch mavros mavros_node.launch
```

### 5. MAVLink and PX4

rosbridge is a ROS graph client only. For real flight you must additionally run
a MAVLink link between ROS and the flight controller. PX4 SITL plus a local
MAVLink bridge is a common setup:

```bash
# PX4 SITL (in the PX4 repo, separate terminal)
make px4_sitl_default

# MAVLink bridge to PX4's local UDP port
ros2 launch mavlink_router mavlink_router.launch
# or, to MAVROS from PX4's TCP port
ros2 run mavros mavros_node --ros-args -r fcu_url:=tcp://127.0.0.1:5760
```

Confirm MAVROS is connected before arming anything:

```bash
ros2 topic echo /mavros/state --once
```

### Running ROS in Distrobox

This project is developed inside a ROS 2 Distrobox that uses **host networking**,
so a rosbridge server inside the container is reachable from the host at
`ws://localhost:9090`. No port forwarding is required. Verify from the host:

```bash
curl -i -N -H "Connection: Upgrade" \
  -H "Upgrade: websocket" -H "Sec-WebSocket-Version: 13" \
  -H "Sec-WebSocket-Key: test" http://localhost:9090
```

## Bindings

A *binding* maps a logical action (Joy, arm, land, ...) to a real ROS name and
message type. Two presets ship with the app:

- **UasDraw** — requires a separately running `/UasDraw/*` safety wrapper. Each board mode
  (`/UasDraw/manual` … `/UasDraw/mission`) is a plain `std_srvs/srv/Trigger`
  service, so the wrapper owns the PX4 mode encoding.
- **MAVROS (direct)** — the preset for the current workspace launch. Talks to MAVROS directly. Uses `/mavros/cmd/arming`
  (`mavros_msgs/srv/CommandBool`), `/mavros/cmd/land`
  (`mavros_msgs/srv/CommandTOL`) and `/mavros/cmd/command`
  (`mavros_msgs/srv/CommandLong`). There is no `/mavros/set_mode` or
  `/mavros/cmd/rtl`; mode changes go through `MAV_CMD_DO_SET_MODE` (176) with
  PX4 custom mode values (MANUAL=1, ALTCTL=2, POSCTL=3, AUTO=4, ACRO=5,
  OFFBOARD=6, STABILIZED=7; AUTO sub-modes LOITER=3, MISSION=4, RTL=5).

> The direct-MAVROS preset encodes PX4 custom mode numbers. Validate those
> against your firmware before real use. Use the UasDraw wrapper only when it
> is actually installed and running; the current workspace does not launch it.

Every binding can be edited per profile from the Connect screen (long-press or
the overflow menu on a profile card).

## Quick Start (Linux)

```bash
# Install script (provided)
UasDrawController start        # run in debug
UasDrawController run-release  # build + run release
UasDrawController test         # run tests
UasDrawController analyze      # static analysis
```

## Building from Source

```bash
export PATH="$HOME/development/flutter/bin:$PATH"
cd UasDrawControllerApp
flutter pub get
flutter run -d linux
```

## Android

Enable USB debugging and run via Android Studio (`File → Open → UasDrawControllerApp`) or `flutter run -d <device>`.

## Known Gaps

- The ROS workspace still has unresolved interface gaps: `DrawPicture.action`
  is no longer generated, and several `/uas_draw/*` command services the app
  binds (`cancel_drawing`, `pause`, `resume`, `set_pen`, `set_home`,
  `set_origin`, `set_drawing_context`) have no source implementation.
- Flight-command buttons send immediately; there is **no** hold-to-confirm
  interlock yet. Do not rely on the app for arming until that is in place.
- No end-to-end test against a live rosbridge server or real PX4 has been run.

## Development Status

This project is under active development. APIs, bindings and UI are subject to change without notice.

## Tests

```bash
flutter analyze
flutter test
```

## License

MIT License — see [LICENSE](LICENSE) for details.
