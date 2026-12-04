#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

compile_hello_world() {
    WORK_DIR=$(pwd)
    PROJECT_DIR="$WORK_DIR/third_party"
    ARCHIVE_DIR="$WORK_DIR/Archive/out"

    local engine_dir="$1"

    # Determine BUILD_MODE by checking available out directories
    local out_dir="$PROJECT_DIR/$engine_dir/src/out"

    # If all three exist, randomly choose one
    if [[ -d "$out_dir/host_debug" && -d "$out_dir/host_profile" && -d "$out_dir/host_release" ]]; then
        local modes=("debug" "profile" "release")
        BUILD_MODE="${modes[$((RANDOM % 3))]}"
        log_info "Multiple build modes found, randomly selected: $BUILD_MODE"
    elif [[ -d "$out_dir/host_release" ]]; then
        BUILD_MODE="release"
    elif [[ -d "$out_dir/host_profile" ]]; then
        BUILD_MODE="profile"
    elif [[ -d "$out_dir/host_debug" ]]; then
        BUILD_MODE="debug"
    else
        log_error "No valid build mode found in $out_dir"
        exit 1
    fi

    # This step runs before anything is published to OBS, so every input must
    # come from the local engine build: the Dart SDK used by the flutter tool
    # is taken from the same host_* out dir as --local-engine-host below instead
    # of being downloaded by update_dart_sdk.sh. The stamp carries the value
    # update_dart_sdk.sh compares against, so bootstrap skips the download --
    # which is why the stamp is written last: it must not exist unless the SDK
    # is really in place. Nothing in this script aborts on a failed command
    # (no set -e, and run_cmd does not check either), so the install steps
    # are checked here and bail out instead of letting bootstrap continue.
    local flutter_root="$PROJECT_DIR/flutter_flutter"
    local dart_sdk_src="$out_dir/host_$BUILD_MODE/dart-sdk"
    local dart_sdk_dst="$flutter_root/bin/cache/dart-sdk"
    local dart_sdk_stamp="$flutter_root/bin/cache/engine-dart-sdk.stamp"
    if [[ ! -d "$dart_sdk_src" ]]; then
        log_error "Dart SDK not found in local engine build: $dart_sdk_src"
        exit 1
    fi
    log_info "Installing Dart SDK from local engine build: $dart_sdk_src"
    mkdir -p "$flutter_root/bin/cache"
    rm -rf "$dart_sdk_dst" || {
        log_error "Failed to remove $dart_sdk_dst"
        exit 1
    }
    cp -a "$dart_sdk_src" "$dart_sdk_dst" || {
        log_error "Failed to copy Dart SDK from $dart_sdk_src"
        exit 1
    }
    if [[ ! -x "$dart_sdk_dst/bin/dart" ]]; then
        log_error "Dart SDK from local engine build is incomplete (bin/dart not executable): $dart_sdk_src"
        exit 1
    fi
    cp "$flutter_root/bin/internal/engine.ohos.version" "$dart_sdk_stamp" || {
        log_error "Failed to write $dart_sdk_stamp"
        exit 1
    }

    log_info "Checking Flutter environment"
    run_cmd "flutter doctor -v"

    local hello_world_dir="$PROJECT_DIR/flutter_flutter/examples/hello_world"
    if [[ ! -d "$hello_world_dir" ]]; then
        log_error "Directory $hello_world_dir does not exist"
        exit 1
    fi

    log_info "Detaching hello_world from root workspace"
    local root_pubspec="$PROJECT_DIR/flutter_flutter/pubspec.yaml"
    if [[ -f "$root_pubspec" ]]; then
        sed -i '/^  - examples\/hello_world$/d' "$root_pubspec"
    fi
    sed -i '/^resolution: workspace$/d' "$hello_world_dir/pubspec.yaml"
    rm -rf "$hello_world_dir/.dart_tool" "$hello_world_dir/pubspec.lock"

    cd "$hello_world_dir"

    log_info "Building hello_world in $BUILD_MODE mode"
    local build_cmd="flutter build hap --$BUILD_MODE -t lib/main_ohos.dart --local-engine-src-path=$PROJECT_DIR/$engine_dir/src --local-engine=ohos_${BUILD_MODE}_arm64 --local-engine-host=host_$BUILD_MODE"
    run_cmd "$build_cmd"

    # Archive HAP file
    local hap_source="$hello_world_dir/ohos/entry/build/default/outputs/default/entry-default-unsigned.hap"
    local hap_dest="$ARCHIVE_DIR/entry-default-unsigned.hap"

    if [[ -f "$hap_source" ]]; then
        log_info "Copying HAP file to archive"
        run_cmd "cp $hap_source $hap_dest"
    else
        log_error "HAP file not found: $hap_source"
        exit 1
    fi
}

compile_hello_world "$@"