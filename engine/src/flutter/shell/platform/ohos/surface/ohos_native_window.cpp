/*
 * Copyright 2013 The Flutter Authors. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE file.
 *
 */

#include "flutter/shell/platform/ohos/surface/ohos_native_window.h"

#include "flutter/display_list/geometry/dl_geometry_types.h"
#include "flutter/fml/logging.h"
#include "flutter/shell/platform/ohos/ohos_app_framework_type_recorder.h"

namespace flutter {

void OHOSNativeWindow::MaybeReportFrameworkType() {
  // Every NativeWindow must report its framework type -- onscreen AND
  // offscreen. Construction is the single choke point that no future
  // window-creation path can bypass. The recorder checks LTPO state and
  // skips when disabled (system stays at default off). Fake windows
  // (is_fake_window_=true) skip the report.
  //
  // Why a synchronous NDK call in the ctor is acceptable (the "heavy
  // constructor" trade-off, decided deliberately):
  //  - SET_APP_FRAMEWORK_TYPE is a window-attribute setter of the same
  //    class as the SET_BUFFER_GEOMETRY call already made at window setup
  //    (see OHOSSurface::PrepareOffscreenWindow); it is not a per-frame
  //    or high-frequency path.
  //  - It runs once per window lifetime, only on window creation/change.
  //  - Deferring it (posting to another task runner) would capture the raw
  //    OHNativeWindow handle beyond the ctor and could push to an already
  //    freed handle; synchronous keeps the handle provably alive.
  //  - Failure is non-fatal: the recorder logs and returns, window
  //    validity is unaffected.
  //  - Cost is observable via the SetAppFrameworkType trace event, so the
  //    assumption above can be validated with a trace before any further
  //    optimization (e.g. recorder-side batching) is attempted.
  if (!is_fake_window_ && window_ != nullptr) {
    std::shared_ptr<OhosAppFrameworkTypeRecorder> recorder =
        OhosAppFrameworkTypeRecorder::GetInstance();
    if (recorder != nullptr) {
      recorder->ApplyToSystem(window_);
    }
  }
}

OHOSNativeWindow::OHOSNativeWindow(Handle window)
    : window_(window), is_fake_window_(false) {
  FML_LOG(INFO) << " native_window:" << (int64_t)window_;
  MaybeReportFrameworkType();
}

OHOSNativeWindow::OHOSNativeWindow(Handle window, bool is_fake_window)
    : window_(window), is_fake_window_(is_fake_window) {
  MaybeReportFrameworkType();
}

OHOSNativeWindow::~OHOSNativeWindow() {
  if (window_ != nullptr) {
    window_ = nullptr;
  }
}

bool OHOSNativeWindow::IsValid() const {
  return window_ != nullptr;
}

DlISize OHOSNativeWindow::GetSize() const {
  if (window_ != nullptr) {
    int32_t width, height;
    int ret = OH_NativeWindow_NativeWindowHandleOpt(
        window_, GET_BUFFER_GEOMETRY, &height, &width);
    if (ret != 0) {
      FML_LOG(ERROR) << "OH_NativeWindow_NativeWindowHandleOpt GetSize err:"
                     << ret;
      return DlISize(0, 0);
    }
    return DlISize(width, height);
  }
  return DlISize(0, 0);
}

void OHOSNativeWindow::SetSize(int width, int height) {
  if (window_ != nullptr) {
    int ret = OH_NativeWindow_NativeWindowHandleOpt(
        window_, SET_BUFFER_GEOMETRY, width, height);
    if (ret != 0) {
      FML_LOG(ERROR) << "OHOSNativeWindow setSize failed:" << ret;
    }
  }
  return;
}

OHOSNativeWindow::Handle OHOSNativeWindow::Gethandle() const {
  return window_;
}

OHOSNativeWindow::Handle OHOSNativeWindow::handle() const {
  return window_;
}

}  // namespace flutter
