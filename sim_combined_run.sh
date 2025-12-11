#!/bin/bash
set -e

########################################
# USER CONFIG
########################################
AUTOPILOT="${AUTOPILOT:-px4}"
HEADLESS="${HEADLESS:-false}"
CAMERA="${CAMERA:-true}"
LIDAR="${LIDAR:-true}"

# base subnets (2 octets): these get offset by INSTANCE on the second octet
SIM_SUBNET_BASE="${SIM_SUBNET_BASE:-${SIM_SUBNET:-10.42}}"
AIR_SUBNET_BASE="${AIR_SUBNET_BASE:-${AIR_SUBNET:-10.22}}"

INSTANCE="${INSTANCE:-0}"

SIM_ID="${SIM_ID:-100}"
GROUND_ID="${GROUND_ID:-101}"

NUM_QUADS="${NUM_QUADS:-2}"
NUM_VTOLS="${NUM_VTOLS:-0}"
WORLD="${WORLD:-impalpable_greyness}"

RTF="${RTF:-1.0}"
START_AS_PAUSED="${START_AS_PAUSED:-false}"
GND_CONTAINER="${GND_CONTAINER:-true}"
DEV="${DEV:-false}"

########################################
# COMPUTE SUBNETS (INSTANCE ISOLATION)
########################################
parse_two_octets() {
  local base="$1"
  local b1 b2
  b1=$(echo "$base" | cut -d'.' -f1)
  b2=$(echo "$base" | cut -d'.' -f2)
  echo "$b1" "$b2"
}

read SIM_B1 SIM_B2 < <(parse_two_octets "$SIM_SUBNET_BASE")
read AIR_B1 AIR_B2 < <(parse_two_octets "$AIR_SUBNET_BASE")

SIM_NET_B2=$((SIM_B2 + INSTANCE))
AIR_NET_B2=$((AIR_B2 + INSTANCE))

# these are 2-octet prefixes; the third and fourth octets are chosen per use
SIM_SUBNET="${SIM_B1}.${SIM_NET_B2}"   # e.g. 10.42, 10.43, ...
AIR_SUBNET="${AIR_B1}.${AIR_NET_B2}"   # e.g. 10.22, 10.23, ...

NAME_NET_SIM="aas-sim-net-inst${INSTANCE}"
NAME_NET_AIR="aas-air-net-inst${INSTANCE}"

NAME_SIM_CNT="simulation-container-inst${INSTANCE}"
NAME_GND_CNT="ground-container-inst${INSTANCE}"

echo "=== NETWORK CONFIG ==="
echo "SIM SUBNET: ${SIM_SUBNET}.0.0/16"
echo "AIR SUBNET: ${AIR_SUBNET}.0.0/16"

########################################
# DESKTOP / X11
########################################
xhost +local:docker >/dev/null 2>&1 || true

RES=$(xrandr 2>/dev/null | grep " connected" | head -1 | grep -oE "[0-9]+x[0-9]+")
if [[ "$RES" =~ ^[0-9]+x[0-9]+$ ]]; then
  SCREEN_WIDTH=${RES%x*}
  SCREEN_HEIGHT=${RES#*x}
else
  SCREEN_WIDTH=1920
  SCREEN_HEIGHT=1080
fi

SCREEN_SCALE=$(( SCREEN_HEIGHT * 100 / 1080 ))

calc_pos() {
    local n=$1
    X_POS=$(( (50 + n * 50) * SCREEN_SCALE / 100 ))
    Y_POS=$(( (n * 125) * SCREEN_SCALE / 100 ))
}

########################################
# DEV MOUNTS
########################################
if [[ "$DEV" == "true" ]]; then
  SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  DEV_SIM_OPTS="-v ${SCRIPT_DIR}/../simulation/simulation_resources:/aas/simulation_resources:cached"
  DEV_GND_OPTS="-v ${SCRIPT_DIR}/../ground/ground_resources:/aas/ground_resources:cached -v ${SCRIPT_DIR}/../ground/ground_ws/src:/aas/ground_ws/src:cached"
  DEV_AIR_OPTS="-v ${SCRIPT_DIR}/../aircraft/aircraft_resources:/aas/aircraft_resources:cached -v ${SCRIPT_DIR}/../aircraft/aircraft_ws/src:/aas/aircraft_ws/src:cached"
else
  DEV_SIM_OPTS=""
  DEV_GND_OPTS=""
  DEV_AIR_OPTS=""
fi

########################################
# CREATE NETWORKS
########################################
docker network inspect "$NAME_NET_SIM" >/dev/null 2>&1 || \
  docker network create --subnet=${SIM_SUBNET}.0.0/16 "$NAME_NET_SIM"

docker network inspect "$NAME_NET_AIR" >/dev/null 2>&1 || \
  docker network create --subnet=${AIR_SUBNET}.0.0/16 "$NAME_NET_AIR"

########################################
# ENV BLOCK (NVIDIA / GUI)
########################################
NVIDIA_ENV="\
  -e NVIDIA_VISIBLE_DEVICES=all \
  -e NVIDIA_DRIVER_CAPABILITIES=graphics,compute,utility \
  -e __GLX_VENDOR_LIBRARY_NAME=nvidia \
  -e DISPLAY=$DISPLAY \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
"

########################################
# LAUNCH SIMULATION CONTAINER
########################################
calc_pos 0

SIM_CMD="docker run -it --rm \
  --gpus all \
  $NVIDIA_ENV \
  -e AUTOPILOT=$AUTOPILOT \
  -e HEADLESS=$HEADLESS \
  -e CAMERA=$CAMERA \
  -e LIDAR=$LIDAR \
  -e WORLD=$WORLD \
  -e NUM_QUADS=$NUM_QUADS \
  -e NUM_VTOLS=$NUM_VTOLS \
  -e SIM_ID=$SIM_ID \
  -e GROUND_ID=$GROUND_ID \
  -e SIM_SUBNET=$SIM_SUBNET \
  -e AIR_SUBNET=$AIR_SUBNET \
  -e SIMULATED_TIME=true \
  -e RTF=$RTF \
  -e START_AS_PAUSED=$START_AS_PAUSED \
  --privileged \
  --net=$NAME_NET_SIM --ip=${SIM_SUBNET}.90.${SIM_ID} \
  --name $NAME_SIM_CNT \
  $DEV_SIM_OPTS \
  --entrypoint tmuxinator \
  aas-dev-image start -p /aas/simulation.yml.erb"

xterm -title "Simulation" -geometry "100x32+${X_POS}+${Y_POS}" \
  -fa Monospace -fs 10 -hold \
  -e bash -c "$SIM_CMD" &

########################################
# LAUNCH GROUND SYSTEM CONTAINER
########################################
if [[ "$GND_CONTAINER" == "true" ]]; then
  calc_pos 1

  GND_CMD="docker run -it --rm \
    --gpus all \
    $NVIDIA_ENV \
    -e SIM_SUBNET=$SIM_SUBNET \
    -e AIR_SUBNET=$AIR_SUBNET \
    -e SIM_ID=$SIM_ID \
    -e GROUND_ID=$GROUND_ID \
    -e ROS_DOMAIN_ID=$GROUND_ID \
    --privileged \
    --net=$NAME_NET_SIM --ip=${SIM_SUBNET}.90.${GROUND_ID} \
    --name $NAME_GND_CNT \
    $DEV_GND_OPTS \
    --entrypoint tmuxinator \
    aas-dev-image start -p /aas/ground.yml.erb"

  xterm -title "Ground" -fa Monospace -fs 10 \
    -geometry "100x32+${X_POS}+${Y_POS}" -hold \
    -e bash -c "$GND_CMD" &

  # also connect to AIR network
  docker network connect --ip=${AIR_SUBNET}.90.${GROUND_ID} "$NAME_NET_AIR" "$NAME_GND_CNT" || true
fi

########################################
# LAUNCH AIRCRAFT CONTAINERS
########################################
DRONE_ID=1

launch_aircraft() {
  local type="$1"
  local count="$2"

  for n in $(seq 1 "$count"); do
    calc_pos $((DRONE_ID + 1))
    local NAME_AIR="aircraft-inst${INSTANCE}_${DRONE_ID}"

    AIR_CMD="docker run -it --rm \
      --gpus all \
      $NVIDIA_ENV \
      -e DRONE_TYPE=$type \
      -e DRONE_ID=$DRONE_ID \
      -e SIM_SUBNET=$SIM_SUBNET \
      -e AIR_SUBNET=$AIR_SUBNET \
      -e SIM_ID=$SIM_ID \
      -e GROUND_ID=$GROUND_ID \
      -e ROS_DOMAIN_ID=$DRONE_ID \
      --privileged \
      --net=$NAME_NET_SIM --ip=${SIM_SUBNET}.90.${DRONE_ID} \
      --name $NAME_AIR \
      $DEV_AIR_OPTS \
      --entrypoint tmuxinator \
      aas-dev-image start -p /aas/aircraft.yml.erb"

    xterm -title "${type^^}-${DRONE_ID}" -fa Monospace -fs 10 \
      -geometry "100x32+${X_POS}+${Y_POS}" \
      -hold -e bash -c "$AIR_CMD" &

    docker network connect --ip=${AIR_SUBNET}.90.${DRONE_ID} "$NAME_NET_AIR" "$NAME_AIR" || true

    DRONE_ID=$((DRONE_ID + 1))
  done
}

launch_aircraft quad "$NUM_QUADS"
launch_aircraft vtol "$NUM_VTOLS"

########################################
# WAIT + CLEANUP
########################################
echo ""
echo "=============================="
echo "Simulation running. Press key."
echo "=============================="
read -n 1 -s

echo "Stopping containers..."
docker ps -a --format '{{.Names}}' | grep -E "inst${INSTANCE}" | xargs -r docker stop

echo "Removing networks..."
docker network rm "$NAME_NET_SIM" "$NAME_NET_AIR" >/dev/null 2>&1 || true

pkill -f "xterm .*Simulation" 2>/dev/null || true
pkill -f "xterm .*Ground" 2>/dev/null || true
pkill -f "xterm .*QUAD" 2>/dev/null || true
pkill -f "xterm .*VTOL" 2>/dev/null || true

echo "Cleanup complete."

