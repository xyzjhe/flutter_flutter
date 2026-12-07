/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */
#include "flutter/shell/platform/ohos/ohos_app_framework_type_recorder.h"

#include <native_window/external_window.h>
#include <mutex>

#include "flutter/fml/logging.h"
#include "flutter/fml/trace_event.h"

namespace flutter {

// Singleton state, guarded by instance_mutex. Same rationale/contract as
// OhosVsyncVotingMgr::GetInstance/ResetInstance: a plain std::mutex (not
// call_once) so ResetInstance() can re-arm; instance_mutex is a leaf lock;
// the constructor runs under it so it must not re-enter GetInstance() or
// take other locks, otherwise it deadlocks (the mutex is intentionally
// non-recursive). NOTE: this is the SINGLETON lock only -- there is no data
// mutex; ltpo_state_ is std::atomic (lock-free), and surface fill is not
// stored at all (passed per-apply).
static std::shared_ptr<OhosAppFrameworkTypeRecorder> instance = nullptr;
static std::mutex instance_mutex;

std::shared_ptr<OhosAppFrameworkTypeRecorder>
OhosAppFrameworkTypeRecorder::GetInstance() {
  // Taking the lock on every call is acceptable here: this is not a hot
  // path, and the mutex is what makes ResetInstance() possible.
  std::lock_guard<std::mutex> lock(instance_mutex);
  if (instance == nullptr) {
    instance = std::make_shared<OhosAppFrameworkTypeRecorder>();
  }
  return instance;
}

void OhosAppFrameworkTypeRecorder::ResetInstance() {
  // Move the old instance out and destroy it only AFTER the lock is released,
  // keeping the critical section trivial so instance_mutex stays a leaf lock.
  std::shared_ptr<OhosAppFrameworkTypeRecorder> old_instance;
  {
    std::lock_guard<std::mutex> lock(instance_mutex);
    old_instance.swap(instance);
  }
  // old_instance is destroyed here, outside the lock. The next GetInstance()
  // call constructs a fresh instance.
}

OhosAppFrameworkTypeRecorder::OhosAppFrameworkTypeRecorder() = default;
OhosAppFrameworkTypeRecorder::~OhosAppFrameworkTypeRecorder() = default;

constexpr char kLtpoEnableStr[] = "E_LTPO";
constexpr char kSurfaceFillPartialStr[] = "PF_SURF";
constexpr char kSurfaceFillFullStr[] = "FF_SURF";

static const char* GetLtpoStateString(
    OhosAppFrameworkTypeRecorder::LtpoState state) {
  switch (state) {
    case OhosAppFrameworkTypeRecorder::LtpoState::kEnable:
      return kLtpoEnableStr;
    case OhosAppFrameworkTypeRecorder::LtpoState::kDisable:
      return "";  // disabled -> no string (don't push)
  }
  return "";  // unreachable; safe fallback if enum gains a value
}

static const char* GetSurfaceFillStateString(
    OhosAppFrameworkTypeRecorder::SurfaceFillState state) {
  switch (state) {
    case OhosAppFrameworkTypeRecorder::SurfaceFillState::kPartialFilled:
      return kSurfaceFillPartialStr;
    case OhosAppFrameworkTypeRecorder::SurfaceFillState::kFullFilled:
      return kSurfaceFillFullStr;
  }
  return "";
}

// Pushes |framework_type| to the system interface SET_APP_FRAMEWORK_TYPE for
// |window| via OH_NativeWindow_NativeWindowHandleOpt. |window| is void* to
// keep the recorder header decoupled from the graphic NDK; here it is cast
// to OHNativeWindow* for the real call.
// DFX: TRACE_EVENT1 marks the apply on the timeline (when + NDK duration +
// the pushed framework_type), free when tracing is off. Logs use WARNING for
// success and ERROR for failure because release builds do not print INFO.
static void SetAppFrameworkTypeToSystem(void* window,
                                        const std::string& framework_type) {
  if (framework_type.empty()) {
    // Never push an empty value: it carries no fields and would overwrite
    // whatever framework type the system already holds for this window.
    return;
  }
  TRACE_EVENT1("flutter", "SET_APP_FRAMEWORK_TYPE", "framework_type",
               framework_type.c_str());
  if (window == nullptr) {
    FML_LOG(ERROR) << "SetAppFrameworkTypeToSystem: window is null, skip";
    return;
  }

  FML_LOG(WARNING) << "SET_APP_FRAMEWORK_TYPE " << framework_type;
  OHNativeWindow* native_window = reinterpret_cast<OHNativeWindow*>(window);
  int ret = OH_NativeWindow_NativeWindowHandleOpt(
      native_window, SET_APP_FRAMEWORK_TYPE, framework_type.c_str());
  if (ret != 0) {
    FML_LOG(ERROR) << "SET_APP_FRAMEWORK_TYPE failed, ret=" << ret;
  }
}

void OhosAppFrameworkTypeRecorder::EnableLtpo() {
  ltpo_state_.store(LtpoState::kEnable, std::memory_order_release);
  TRACE_EVENT1("flutter", "LTPOState", "state", "enable");
  FML_LOG(WARNING) << "LTPO state -> enable";
}

void OhosAppFrameworkTypeRecorder::DisableLtpo() {
  ltpo_state_.store(LtpoState::kDisable, std::memory_order_release);
  TRACE_EVENT1("flutter", "LTPOState", "state", "disable");
  FML_LOG(WARNING) << "LTPO state -> disable";
}

OhosAppFrameworkTypeRecorder::LtpoState
OhosAppFrameworkTypeRecorder::GetLtpoState() const {
  return ltpo_state_.load(std::memory_order_acquire);
}

void OhosAppFrameworkTypeRecorder::ApplyToSystem(void* window) {
  // LTPO field only. kDisable means the LTPO field is empty -> nothing to
  // push (the system keeps its default). Single load: a second load could
  // observe a concurrent DisableLtpo() and race an empty string into the
  // push (see the field-composition note in the header).
  const LtpoState ltpo = ltpo_state_.load(std::memory_order_acquire);
  if (ltpo == LtpoState::kDisable) {
    return;
  }
  SetAppFrameworkTypeToSystem(window, GetLtpoStateString(ltpo));
}

void OhosAppFrameworkTypeRecorder::ApplySurfaceFillToSystem(
    void* window,
    SurfaceFillState state) {
  // Read the LTPO state ONCE: repeated loads could observe a concurrent
  // DisableLtpo() between the reads and race a torn string into the push.
  const LtpoState ltpo = ltpo_state_.load(std::memory_order_acquire);
  const std::string ltpo_part = GetLtpoStateString(ltpo);
  const std::string surface_part = GetSurfaceFillStateString(state);
  // Join non-empty parts with "|" (empty guard lives in
  // SetAppFrameworkTypeToSystem).
  std::string framework_type = ltpo_part;
  if (!surface_part.empty()) {
    if (!framework_type.empty()) {
      framework_type += "|";
    }
    framework_type += surface_part;
  }
  SetAppFrameworkTypeToSystem(window, framework_type);
}

void OhosAppFrameworkTypeRecorder::Clear() {
  ltpo_state_.store(LtpoState::kEnable, std::memory_order_release);
  TRACE_EVENT1("flutter", "LTPOState", "state", "clear->enable");
  FML_LOG(WARNING) << "LTPO state -> enable (Clear)";
}

}  // namespace flutter
