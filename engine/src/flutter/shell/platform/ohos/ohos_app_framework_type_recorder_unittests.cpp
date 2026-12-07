/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

#include <cstddef>

#include "flutter/shell/platform/ohos/ohos_app_framework_type_recorder.h"

#include "flutter/shell/platform/ohos/test_stubs/ace_graphic_ndk_stub.h"
#include "gtest/gtest.h"

namespace flutter {
namespace testing {

namespace {
// Real storage instead of an integral-to-pointer cast (CPF-Flutter unit
// test spec C2): the stub's SET_APP_FRAMEWORK_TYPE branch never
// dereferences the window, but a real address keeps the test safe even if
// the stub (or a __real_ fallback) ever starts touching window fields.
// alignof(OHNativeWindow) is not usable here (opaque NDK type, incomplete
// in this TU), so use std::max_align_t: alignment suitable for any type.
alignas(alignof(std::max_align_t)) static char kFakeWindowStorage[64];
void* const kFakeWindow = kFakeWindowStorage;
}  // namespace

class OhosAppFrameworkTypeRecorderTest : public ::testing::Test {
 protected:
  void SetUp() override { OhosAppFrameworkTypeRecorder::ResetInstance(); }
  void TearDown() override { OhosAppFrameworkTypeRecorder::ResetInstance(); }

  // Resets all g_graphic_stub state and engages the stub (engaged=1) so the
  // wrapped OH_NativeWindow_NativeWindowHandleOpt uses the stubbed branches
  // (SET_APP_FRAMEWORK_TYPE arg capture + fail-mask) instead of __real_.
  GraphicStubKnobGuard stub_guard_;
};

// ---- singleton / lifecycle ----

TEST_F(OhosAppFrameworkTypeRecorderTest, SingletonReturnsSameInstance) {
  auto a = OhosAppFrameworkTypeRecorder::GetInstance();
  auto b = OhosAppFrameworkTypeRecorder::GetInstance();
  EXPECT_EQ(a.get(), b.get());
}

TEST_F(OhosAppFrameworkTypeRecorderTest, ResetInstanceProducesFreshInstance) {
  auto first = OhosAppFrameworkTypeRecorder::GetInstance();
  first->EnableLtpo();
  ASSERT_EQ(first->GetLtpoState(),
            OhosAppFrameworkTypeRecorder::LtpoState::kEnable);

  OhosAppFrameworkTypeRecorder::ResetInstance();
  auto fresh = OhosAppFrameworkTypeRecorder::GetInstance();
  EXPECT_NE(first.get(), fresh.get());
  EXPECT_EQ(fresh->GetLtpoState(),
            OhosAppFrameworkTypeRecorder::LtpoState::kEnable);
}

// ---- LTPO state ----

TEST_F(OhosAppFrameworkTypeRecorderTest, DefaultLtpoIsEnable) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  EXPECT_EQ(r->GetLtpoState(),
            OhosAppFrameworkTypeRecorder::LtpoState::kEnable);
}

TEST_F(OhosAppFrameworkTypeRecorderTest, EnableLtpoSetsState) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->EnableLtpo();
  EXPECT_EQ(r->GetLtpoState(),
            OhosAppFrameworkTypeRecorder::LtpoState::kEnable);
}

TEST_F(OhosAppFrameworkTypeRecorderTest, DisableLtpoSetsState) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->DisableLtpo();
  EXPECT_EQ(r->GetLtpoState(),
            OhosAppFrameworkTypeRecorder::LtpoState::kDisable);
}

TEST_F(OhosAppFrameworkTypeRecorderTest, ClearResetsToEnable) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->DisableLtpo();
  r->Clear();
  EXPECT_EQ(r->GetLtpoState(),
            OhosAppFrameworkTypeRecorder::LtpoState::kEnable);
}

// ---- ApplyToSystem (startup): pushes global LTPO only ----

TEST_F(OhosAppFrameworkTypeRecorderTest, ApplyToSystemPushesEnableLtpo) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->EnableLtpo();
  r->ApplyToSystem(kFakeWindow);
  EXPECT_STREQ(g_stub_last_set_framework_type, "E_LTPO");
}

TEST_F(OhosAppFrameworkTypeRecorderTest, ApplyToSystemSkipsWhenDisabled) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->DisableLtpo();
  r->ApplyToSystem(kFakeWindow);
  // LTPO disabled -> don't push -> capture stays empty.
  EXPECT_STREQ(g_stub_last_set_framework_type, "");
}

// ---- ApplyToSystem repeated calls ----

TEST_F(OhosAppFrameworkTypeRecorderTest, ApplyToSystemPushesEveryCall) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->EnableLtpo();
  r->ApplyToSystem(kFakeWindow);
  EXPECT_STREQ(g_stub_last_set_framework_type, "E_LTPO");

  // Second call (same LTPO) — also pushes (no dedup, every window must report).
  r->ApplyToSystem(kFakeWindow);
  EXPECT_STREQ(g_stub_last_set_framework_type, "E_LTPO");
}

// ---- ApplySurfaceFillToSystem (dynamic): global LTPO + per-window fill ----

TEST_F(OhosAppFrameworkTypeRecorderTest, ApplySurfaceFillFullWithEnableLtpo) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->EnableLtpo();
  r->ApplySurfaceFillToSystem(
      kFakeWindow, OhosAppFrameworkTypeRecorder::SurfaceFillState::kFullFilled);
  EXPECT_STREQ(g_stub_last_set_framework_type, "E_LTPO|FF_SURF");
}

TEST_F(OhosAppFrameworkTypeRecorderTest,
       ApplySurfaceFillPartialWithEnableLtpo) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->EnableLtpo();
  r->ApplySurfaceFillToSystem(
      kFakeWindow,
      OhosAppFrameworkTypeRecorder::SurfaceFillState::kPartialFilled);
  EXPECT_STREQ(g_stub_last_set_framework_type, "E_LTPO|PF_SURF");
}

// Fields are independent: LTPO disabled still reports the surface-fill
// field alone (no "E_LTPO|" prefix, no leading separator).
TEST_F(OhosAppFrameworkTypeRecorderTest,
       ApplySurfaceFillDisabledLtpoPushesFullOnly) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->DisableLtpo();
  r->ApplySurfaceFillToSystem(
      kFakeWindow, OhosAppFrameworkTypeRecorder::SurfaceFillState::kFullFilled);
  EXPECT_STREQ(g_stub_last_set_framework_type, "FF_SURF");
}

TEST_F(OhosAppFrameworkTypeRecorderTest,
       ApplySurfaceFillDisabledLtpoPushesPartialOnly) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->DisableLtpo();
  r->ApplySurfaceFillToSystem(
      kFakeWindow,
      OhosAppFrameworkTypeRecorder::SurfaceFillState::kPartialFilled);
  EXPECT_STREQ(g_stub_last_set_framework_type, "PF_SURF");
}

// ---- edge / failure paths ----

TEST_F(OhosAppFrameworkTypeRecorderTest, ApplyToSystemNullWindowSkipsNdk) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->EnableLtpo();
  r->ApplyToSystem(nullptr);
  // Null window -> ERROR log + no NDK call -> capture stays empty.
  EXPECT_STREQ(g_stub_last_set_framework_type, "");
}

TEST_F(OhosAppFrameworkTypeRecorderTest, ApplySurfaceFillNdkFailureNoCrash) {
  auto r = OhosAppFrameworkTypeRecorder::GetInstance();
  r->EnableLtpo();
  g_stub_graphic_fail_mask = kStubFailSetAppFrameworkType;
  EXPECT_NO_FATAL_FAILURE(r->ApplySurfaceFillToSystem(
      kFakeWindow,
      OhosAppFrameworkTypeRecorder::SurfaceFillState::kFullFilled));
  // Stub captures the arg before returning the failed ret.
  EXPECT_STREQ(g_stub_last_set_framework_type, "E_LTPO|FF_SURF");
}

}  // namespace testing
}  // namespace flutter
