/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */
#ifndef FLUTTER_SHELL_PLATFORM_OHOS_OHOS_APP_FRAMEWORK_TYPE_RECORDER_H_
#define FLUTTER_SHELL_PLATFORM_OHOS_OHOS_APP_FRAMEWORK_TYPE_RECORDER_H_

#include <atomic>
#include <memory>
#include <string>

namespace flutter {

// OhosAppFrameworkTypeRecorder reports the app framework type (LTPO +
// surface-fill) to the system interface SET_APP_FRAMEWORK_TYPE for a native
// window.

//   - LTPO    : global, static. Set once at engine creation, stored in a
//               std::atomic, read lock-free.
//   - Surface : not stored. Passed per-apply so each window can carry its
//               own fill state without a global collision.

// Field composition: the two fields are managed INDEPENDENTLY -- one field
// being absent never suppresses the other. They are joined with "|" only at
// apply time, and empty fields are never emitted (no leading separator).
// All possible combinations:

//   ApplyToSystem (LTPO field only):
//     LTPO kEnable            -> "E_LTPO"
//     LTPO kDisable           -> no push (the LTPO field has no "off" value;
//                                 the system keeps its default)

//   ApplySurfaceFillToSystem (LTPO + surface-fill fields):
//     kEnable  + kFullFilled    -> "E_LTPO|FF_SURF"
//     kEnable  + kPartialFilled -> "E_LTPO|PF_SURF"
//     kDisable + kFullFilled    -> "FF_SURF"  (surface fill is still
//     kDisable + kPartialFilled -> "PF_SURF"   reported on its own)

// Layering: a leaf module (no vsync/voting/texture headers), so sibling
// modules can depend on it without coupling to each other.

// Reporting policy (who reports / who does NOT):
//   Reports    : Flutter-owned NativeWindows -- onscreen AND offscreen --
//                report at construction via ApplyToSystem() (see the
//                OHOSNativeWindow 1-arg ctor). Construction is the single
//                choke point no window-creation path can bypass; fake
//                windows (2-arg ctor) do not report.
//   Does NOT   : external-texture producer windows. Their content is
//                produced by external sources (video/camera), not by
//                Flutter; the system does not need the tag on producer
//                windows. Verified on device (2026-12). The legacy
//                "Flutter-Input" tag formerly written on producer windows
//                was confirmed unused and removed. Do not re-add reporting
//                on the producer path without re-verification against the
//                system side.
class OhosAppFrameworkTypeRecorder {
 public:
  // Hardcoded states. The string each enumerator maps to is defined inside
  // the .cpp; external code never sees the string.
  enum class LtpoState {
    kEnable,   // "E_LTPO" (default) — push to system to enable LTPO
    kDisable,  // don't push — system stays at its default (off)
  };
  enum class SurfaceFillState {
    kPartialFilled,  // "PF_SURF"
    kFullFilled,     // "FF_SURF"
  };

  OhosAppFrameworkTypeRecorder();
  ~OhosAppFrameworkTypeRecorder();

  OhosAppFrameworkTypeRecorder(const OhosAppFrameworkTypeRecorder&) = delete;
  OhosAppFrameworkTypeRecorder& operator=(const OhosAppFrameworkTypeRecorder&) =
      delete;

  static std::shared_ptr<OhosAppFrameworkTypeRecorder> GetInstance();

  // Test-only: destroys the singleton so the next GetInstance() rebuilds it.
  static void ResetInstance();

  // ---- LTPO setters (global, static, lock-free atomic store) ----
  void EnableLtpo();   // -> push "E_LTPO" to system
  void DisableLtpo();  // -> don't push (system default off)

  LtpoState GetLtpoState() const;

  // ---- Apply (report to system) ----

  // Startup apply: if LTPO enabled, pushes "E_LTPO" to the system. If
  // disabled, skips (system stays at default off). Called per-window — every
  // NativeWindow must be reported.
  // |window| is void* to keep this header decoupled from the graphic NDK;
  // the .cpp casts it to OHNativeWindow*.
  void ApplyToSystem(void* window);

  // Dynamic per-window apply: joins the global LTPO field with this
  // window's surface-fill field. The fields are independent -- the surface
  // fill is reported even when LTPO is disabled (see "Field composition"
  // above for the exact string per combination). Surface fill is passed
  // per-call (not stored) so multiple windows with different fill states do
  // not collide. Reserved entry; no caller wired yet.
  void ApplySurfaceFillToSystem(void* window, SurfaceFillState state);

  // Resets LTPO to kEnable (default). Mainly for tests / teardown.
  void Clear();

 private:
  std::atomic<LtpoState> ltpo_state_{LtpoState::kEnable};
};

}  // namespace flutter

#endif  // FLUTTER_SHELL_PLATFORM_OHOS_OHOS_APP_FRAMEWORK_TYPE_RECORDER_H_
