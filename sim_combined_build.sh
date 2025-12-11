#!/bin/bash

# Exit immediately if a command exits with a non-zero status
set -e

# Find the script's path
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

if [ "${CLEAN_BUILD:-false}" = "true" ]; then
  rm -rf "${SCRIPT_DIR}/../github_clones"
  # remove previous images if they exist
  docker rmi aircraft-image:latest ground-image:latest simulation-image:latest aas-dev-image:latest || true
  docker builder prune -f
fi

BUILD_DOCKER=true
if [ "${CLONE_ONLY:-false}" = "true" ]; then
  BUILD_DOCKER=false
fi

# Create a folder (ignored by git) to clone GitHub repos
CLONE_DIR="${SCRIPT_DIR}/../github_clones"
mkdir -p "$CLONE_DIR"

REPOS=( # Format: "URL;BRANCH;LOCAL_DIR_NAME"
  # Simulation / PX4 / ArduPilot / flight_review
  "https://github.com/PX4/PX4-Autopilot.git;v1.16.0;PX4-Autopilot"
  "https://github.com/ArduPilot/ardupilot.git;Copter-4.6.2;ardupilot"
  "https://github.com/ArduPilot/ardupilot_gazebo.git;main;ardupilot_gazebo"
  "https://github.com/PX4/flight_review.git;main;flight_review"
  # Ground image
  "https://github.com/mavlink/c_library_v2;master;c_library_v2"
  # Aircraft image
  "https://github.com/PX4/px4_msgs.git;release/1.16;px4_msgs"
  "https://github.com/eProsima/Micro-XRCE-DDS-Agent.git;master;Micro-XRCE-DDS-Agent"
  # "https://github.com/microsoft/onnxruntime.git;v1.22.1;onnxruntime" # Only for the deployment build
  "https://github.com/PRBonn/kiss-icp.git;main;kiss-icp"
)

for repo_info in "${REPOS[@]}"; do
  IFS=';' read -r url branch dir <<< "$repo_info"
  TARGET_DIR="${CLONE_DIR}/${dir}"
  if [ -d "$TARGET_DIR" ]; then
    cd "$TARGET_DIR"
    BRANCH_NAME=$(git branch --show-current || true)
    TAGS=$(git tag --points-at HEAD || true)
    echo "There is a clone of ${dir} on branch: ${BRANCH_NAME}, tags: [${TAGS}]"
    cd "$CLONE_DIR"
  else
    echo "Clone not found, cloning ${dir}..."
    TEMP_DIR="${TARGET_DIR}_temp"
    rm -rf "$TEMP_DIR"
    git clone --depth 1 --branch "$branch" --recursive "$url" "$TEMP_DIR" && mv "$TEMP_DIR" "$TARGET_DIR"
  fi
done

if [ "$BUILD_DOCKER" = "true" ]; then
  # Make sure AAS's Git LFS simulation resources are pulled
  git lfs install
  git lfs pull

  # Build the unified image (name it however you like)
  docker build -t aas-dev-image \
    -f "${SCRIPT_DIR}/docker/Dockerfile.combined" \
    "${SCRIPT_DIR}/.."

else
  echo "Skipping Docker build (CLONE_ONLY=true)"
fi

