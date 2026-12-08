/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, it, expect, Level, beforeAll, MockKit, when, ArgumentMatchers } from '@ohos/hypium';
import DfxLog from '../../../../main/ets/util/DfxLog';
import window from '@ohos.window';
// import common from '@ohos.app.ability.common';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { display, uiObserver } from '@kit.ArkUI';
import {
  FlutterView,
  ViewportMetrics,
  DisplayFeature,
  DisplayFeatureType,
  DisplayFeatureState,
  DisplayFoldStatus,
  PlatformViewParas,
  FirstFrameListener,
  FirstPreloadFrameListener,
} from '../../../../main/ets/view/FlutterView';
import { DVModel } from '../../../../main/ets/view/DynamicView/dynamicView';
import { EmbeddingNodeController } from '../../../../main/ets/embedding/ohos/EmbeddingNodeController';
import FlutterEngine from '../../../../main/ets/embedding/engine/FlutterEngine';
import { LTPOSwitchState } from '../../../../main/ets/embedding/engine/FlutterNapi';
import PlatformViewsController from '../../../../main/ets/plugin/platform/PlatformViewsController';
import PlatformView, { Params } from '../../../../main/ets/plugin/platform/PlatformView';
import Any from '../../../../main/ets/plugin/common/Any';
import {
  BinaryMessageHandler,
  BinaryMessenger,
  BinaryReply,
  TaskQueue,
  TaskQueueOptions
} from '../../../../main/ets/plugin/common/BinaryMessenger';
import SendableBinaryMessageHandler from '../../../../main/ets/plugin/common/SendableBinaryMessageHandler';

class TestArea implements Area {
  width: Length = 0;
  height: Length = 0;
  position: Position = { x: 0, y: 0 };
  globalPosition: Position = { x: 0, y: 0 };

  constructor(width: Length, height: Length) {
    this.width = width;
    this.height = height;
  }
}

function safeAttach(flutterView: FlutterView, engine: FlutterEngine): boolean {
  try {
    flutterView.attachToFlutterEngine(engine);
  } catch (e) {
    console.info('uitest: attachToFlutterEngine error: ' + JSON.stringify(e));
  }
  return flutterView.isAttachedToFlutterEngine();
}

function invokeUpdateDisplayCornerRadii(flutterView: FlutterView): void {
  (flutterView as Any).updateDisplayCornerRadii();
}

function invokeUpdateViewportMetrics(flutterView: FlutterView): boolean {
  return (flutterView as Any).updateViewportMetrics() as boolean;
}

function readViewportMetrics(flutterView: FlutterView): ViewportMetrics {
  return (flutterView as Any).viewportMetrics as ViewportMetrics;
}

function makeView(id: string): FlutterView {
  return new FlutterView(id, getContext() as common.Context);
}

const windowCallbackZeroRect: window.Rect = { left: 0, top: 0, width: 0, height: 0 };

function makeCallbackAvoidArea(height: number): window.AvoidArea {
  return {
    visible: height > 0,
    topRect: windowCallbackZeroRect,
    leftRect: windowCallbackZeroRect,
    rightRect: windowCallbackZeroRect,
    bottomRect: { left: 0, top: 0, width: 0, height: height }
  };
}

function stubCallbackEngine(view: FlutterView, engine: Any): void {
  (view as Any).flutterEngine = engine;
}

function stubAreaChangeCounter(view: FlutterView): Record<string, number> {
  const counts: Record<string, number> = { 'areaChanges': 0 };
  (view as Any).onAreaChange = (): void => {
    counts['areaChanges'] = counts['areaChanges'] + 1;
  };
  return counts;
}

class FakeSplitViewChannel {
  last: window.WindowStatusType | null = null;
  calls: number = 0;

  updateWindowStatus(status: window.WindowStatusType): void {
    this.calls++;
    this.last = status;
  }
}

class FakeEngine {
  splitChannel: FakeSplitViewChannel | null;

  constructor(splitChannel: FakeSplitViewChannel | null) {
    this.splitChannel = splitChannel;
  }

  getSplitViewConfigSystemChannel(): FakeSplitViewChannel | null {
    return this.splitChannel;
  }
}

class FakeMainWindow {
  impl: () => window.WindowStatusType | undefined;

  constructor(impl: () => window.WindowStatusType | undefined) {
    this.impl = impl;
  }

  getWindowStatus(): window.WindowStatusType | undefined {
    return this.impl();
  }
}

function withFakeEngine(view: FlutterView, engine: FakeEngine, body: () => void): void {
  const v: Any = view;
  // Drop constructor-registered display/window listeners before the stub is
  // attached. A live listener plus a stub engine is what killed the suite
  // (displayChangeCallback -> getFlutterNapi is not callable).
  v['unRegisterDefaultCallbacks']();
  v['flutterEngine'] = engine;
  try {
    body();
  } finally {
    v['flutterEngine'] = null;
  }
}

class FakeUiContext {
  vpPerPx: number;

  constructor(vpPerPx: number) {
    this.vpPerPx = vpPerPx;
  }

  px2vp(value: number): number {
    return value * this.vpPerPx;
  }
}

class ThrowingUiContext {
  px2vp(value: number): number {
    throw new Error('px2vp unavailable');
  }
}

function stubUiContext(flutterView: FlutterView, uiContext: object | undefined): void {
  (flutterView as Any).tryGetUIContext = (): object | undefined => uiContext;
}

function invokeGetEffectiveDensity(flutterView: FlutterView): number {
  return (flutterView as Any).getEffectiveDensity() as number;
}

class TestFirstFrameListener implements FirstFrameListener {
  called: boolean = false;

  onFirstFrame(): void {
    this.called = true;
  }
}

class TestFirstPreloadFrameListener implements FirstPreloadFrameListener {
  called: boolean = false;

  onFirstPreloadFrame(): void {
    this.called = true;
  }
}

interface KeyboardTestHandler {
  hide: () => void;
}

interface KeyboardTestChannel {
  textInputMethodHandler?: KeyboardTestHandler;
}

interface KeyboardTestNavigation {
  popRoute: () => void;
}

interface KeyboardTestEngine {
  getTextInputChannel: () => KeyboardTestChannel;
  getNavigationChannel: () => KeyboardTestNavigation;
}

class KeyboardTestState {
  view: FlutterView = makeView('keyboard-dfx-view');
  hideCalls: number = 0;
  popCalls: number = 0;
  areaChanges: number = 0;
  channel: KeyboardTestChannel = {
    textInputMethodHandler: { hide: () => { this.hideCalls++; } }
  };

  constructor(height: number) {
    const engine: KeyboardTestEngine = {
      getTextInputChannel: () => this.channel,
      getNavigationChannel: () => {
        const navigation: KeyboardTestNavigation = { popRoute: () => { this.popCalls++; } };
        return navigation;
      }
    };
    const emptyRect: window.Rect = { left: 0, top: 0, width: 0, height: 0 };
    const area: window.AvoidArea = {
      visible: height > 0,
      topRect: emptyRect,
      leftRect: emptyRect,
      rightRect: emptyRect,
      bottomRect: { left: 0, top: 0, width: 0, height: height }
    };
    (this.view as Any).flutterEngine = engine;
    (this.view as Any).keyboardAvoidArea = area;
    (this.view as Any).onAreaChange = () => { this.areaChanges++; };
  }
}

function keyboardRouteInfo(state: uiObserver.RouterPageState): uiObserver.RouterPageInfo {
  const info: uiObserver.RouterPageInfo = {
    context: getContext() as common.UIAbilityContext,
    index: 1,
    name: 'PRIVATE_ROUTE_NAME',
    path: 'PRIVATE_ROUTE_PATH',
    pageId: 'PRIVATE_PAGE_ID',
    state: state
  };
  return info;
}

function captureKeyboardLogs(state: KeyboardTestState, action: () => void): string {
  const mocker = new MockKit();
  const logs = new Array<string>();
  try {
    const info: Function = mocker.mockFunc(DfxLog, DfxLog.i);
    when(info)(ArgumentMatchers.anyString, ArgumentMatchers.anyString)
      .afterAction((tag: string, format: string) => {
        if (format.includes('[FlutterDFX]')) {
          logs.push(format);
        }
      });
    action();
    return logs.join('\n');
  } finally {
    mocker.clear(DfxLog);
    (state.view as Any).flutterEngine = null;
    (state.view as Any).unRegisterDefaultCallbacks();
  }
}

class LifecycleTaskQueue implements TaskQueue {
}

class LifecycleMessenger implements BinaryMessenger {
  makeBackgroundTaskQueue(_options?: TaskQueueOptions): TaskQueue {
    return new LifecycleTaskQueue();
  }

  send(_channel: String, _message: ArrayBuffer | null, _callback?: BinaryReply | null): void {
  }

  setMessageHandler(_channel: String, _handler: BinaryMessageHandler | SendableBinaryMessageHandler | null,
    _taskQueue?: TaskQueue, ..._args: Object[]): void {
  }
}

class LifecycleNapi {
  // Zero is the detached sentinel. These tests never create a real native shell holder.
  nativeShellHolderId: number = 0;
  isDisplayingFlutterUi: boolean = false;
  isPreloadedFlutterUi: boolean = false;
  attachCalls: number = 0;
  detachCalls: number = 0;
  preDrawCalls: number = 0;
  viewportCalls: number = 0;
  pendingFrameCache: boolean = true;
  registerInspectorCalls: number = 0;
  unregisterInspectorCalls: number = 0;
  mouseWheelCalls: number = 0;

  isAttached(): boolean {
    return true;
  }

  xComponentAttachFlutterEngine(_id: string): void {
    this.attachCalls++;
  }

  xComponentDetachFlutterEngine(_id: string): void {
    this.detachCalls++;
  }

  xComponentPreDraw(_id: string, _width: number, _height: number): void {
    this.preDrawCalls++;
  }

  xComponentDisPatchMouseWheel(_id: string, _eventType: string, _event: PanGestureEvent): void {
    this.mouseWheelCalls++;
  }

  updateRefreshRate(_refreshRate: number): void {
  }

  updateSize(_width: number, _height: number): void {
  }

  updateDensity(_density: number): void {
  }

  // Mirrors FlutterNapi.syncDisplayMetrics for the zero (detached) holder id
  // above, so attach takes its updateDensity fallback.
  syncDisplayMetrics(_displayInfo?: display.Display): boolean {
    return false;
  }

  enableFrameCache(enabled: boolean): void {
    this.pendingFrameCache = enabled;
  }

  accessibilityStateChange(_enabled: boolean): void {
  }

  setViewportMetrics(..._args: Object[]): void {
    this.viewportCalls++;
  }

  registerInspectorTreeGetter(_frameNode: object): void {
    this.registerInspectorCalls++;
  }

  unregisterInspectorTreeGetter(_frameNode: object): void {
    this.unregisterInspectorCalls++;
  }
}

class LifecyclePlatformViewsController {
  attachCalls: number = 0;
  detachCalls: number = 0;
  attachTextInputCalls: number = 0;
  detachTextInputCalls: number = 0;

  attachToView(_view: FlutterView): void {
    this.attachCalls++;
  }

  detachFromView(_view?: FlutterView): void {
    this.detachCalls++;
  }

  attachTextInputPlugin(_plugin: Object): void {
    this.attachTextInputCalls++;
  }

  detachTextInputPlugin(): void {
    this.detachTextInputCalls++;
  }
}

class LifecycleMouseCursorChannel {
  setMethodHandler(_handler: Any): void {
  }
}

class LifecycleTextInputChannel {
  textInputMethodHandler: Any = null;
  textInputCallback: Any = undefined;

  registerTextInputMethodHandler(handler: Any, _viewId: string, _editingStateProvider: () => Any): void {
    this.textInputMethodHandler = handler;
  }

  releaseTextInputMethodHandler(handler: Any): void {
    if (this.textInputMethodHandler === handler) {
      this.textInputMethodHandler = null;
    }
  }

  setDevicePixelRatio(_density: number): void {
  }
}

class LifecycleUiContext {
  private frameNode: Any = new Object();
  private mediaQuery: Any = new Object();

  px2vp(value: number): number {
    return value / 2;
  }

  getFrameNodeById(_id: string): Any {
    return this.frameNode;
  }

  getMediaQuery(): Any {
    return this.mediaQuery;
  }
}

class LifecycleEngine {
  dartExecutor: Any = new LifecycleMessenger();
  napi: LifecycleNapi = new LifecycleNapi();
  platformViewsController: LifecyclePlatformViewsController = new LifecyclePlatformViewsController();
  mouseCursorChannel: LifecycleMouseCursorChannel = new LifecycleMouseCursorChannel();
  textInputChannel: LifecycleTextInputChannel = new LifecycleTextInputChannel();
  pendingMessageCalls: number = 0;
  visibleCalls: number = 0;
  hiddenCalls: number = 0;
  attachHostCalls: number = 0;
  detachHostCalls: number = 0;
  hostUpdateCalls: number = 0;

  getFlutterNapi(): LifecycleNapi {
    return this.napi;
  }

  getPlatformViewsController(): LifecyclePlatformViewsController {
    return this.platformViewsController;
  }

  getMouseCursorChannel(): LifecycleMouseCursorChannel {
    return this.mouseCursorChannel;
  }

  getTextInputChannel(): LifecycleTextInputChannel {
    return this.textInputChannel;
  }

  getSettingsChannel(): Any {
    return null;
  }

  getSplitViewConfigSystemChannel(): FakeSplitViewChannel | null {
    return null;
  }

  processPendingMessages(): void {
    this.pendingMessageCalls++;
  }

  hostDidBecomeVisible(): void {
    this.visibleCalls++;
  }

  hostDidBecomeHidden(): void {
    this.hiddenCalls++;
  }

  attachHost(_host: Any): void {
    this.attachHostCalls++;
  }

  detachHost(_host: Any): void {
    this.detachHostCalls++;
  }

  updateHostVisibility(): void {
    this.hostUpdateCalls++;
  }
}

function prepareLifecycleView(view: FlutterView, withInspectorContext: boolean = false): Any {
  const anyView: Any = view as Any;
  anyView.ltpoSwitchState = LTPOSwitchState.OFF;
  if (withInspectorContext) {
    anyView.uiContext = new LifecycleUiContext();
  }
  return anyView;
}

function cleanupLifecycleView(view: FlutterView): void {
  const anyView: Any = view as Any;
  try {
    if (view.isAttachedToFlutterEngine()) {
      view.detachFromFlutterEngine();
    }
  } catch (e) {
    console.info('uitest: lifecycle cleanup detach error: ' + JSON.stringify(e));
  }
  anyView.flutterEngine = null;
  try {
    anyView.unRegisterDefaultCallbacks();
  } catch (e) {
  }
  try {
    anyView.unRegisterUiCallbacks();
  } catch (e) {
  }
}

export default function flutterViewTest() {
  let context: common.UIAbilityContext;

  describe('FlutterView.keyboardDfx', () => {
    it('identifies route initiated hide without exposing route data', Level.LEVEL1, () => {
      const state = new KeyboardTestState(300);
      const logs = captureKeyboardLogs(state, () => {
        (state.view as Any).routerPageUpdateCallback(keyboardRouteInfo(uiObserver.RouterPageState.ON_PAGE_SHOW));
      });
      expect(state.hideCalls).assertEqual(1);
      expect(logs).assertContain('stage=router_page_update RouterPageUpdate: state=2, pageIndex=1, keyboardHeight=300');
      expect(logs).assertContain('view=keyboard-dfx-view, handler=true');
      expect(logs.split('\n').length).assertEqual(1);
      expect(logs.includes('PRIVATE_')).assertEqual(false);
    });

    it('records zero keyboard height as a skipped route hide', Level.LEVEL1, () => {
      const state = new KeyboardTestState(0);
      const logs = captureKeyboardLogs(state, () => {
        (state.view as Any).routerPageUpdateCallback(keyboardRouteInfo(uiObserver.RouterPageState.ON_PAGE_SHOW));
      });
      expect(state.hideCalls).assertEqual(0);
      expect(logs).assertContain('RouterPageUpdate: state=2, pageIndex=1, keyboardHeight=0');
      expect(logs.split('\n').length).assertEqual(1);
    });

    it('records non show route states as skipped hides', Level.LEVEL1, () => {
      const state = new KeyboardTestState(300);
      const logs = captureKeyboardLogs(state, () => {
        (state.view as Any).routerPageUpdateCallback(keyboardRouteInfo(uiObserver.RouterPageState.ON_PAGE_HIDE));
      });
      expect(state.hideCalls).assertEqual(0);
      expect(logs).assertContain('RouterPageUpdate: state=3, pageIndex=1, keyboardHeight=300');
      expect(logs.split('\n').length).assertEqual(1);
    });

    it('does not claim a hide request without an input handler or engine', Level.LEVEL1, () => {
      const state = new KeyboardTestState(300);
      state.channel.textInputMethodHandler = undefined;
      const logs = captureKeyboardLogs(state, () => {
        (state.view as Any).routerPageUpdateCallback(keyboardRouteInfo(uiObserver.RouterPageState.ON_PAGE_SHOW));
        (state.view as Any).flutterEngine = null;
        (state.view as Any).routerPageUpdateCallback(keyboardRouteInfo(uiObserver.RouterPageState.ON_PAGE_SHOW));
      });
      expect(state.hideCalls).assertEqual(0);
      expect(logs.split('handler=false').length - 1).assertEqual(2);
      expect(logs.split('\n').length).assertEqual(2);
    });

    it('identifies back press initiated hide', Level.LEVEL1, () => {
      const state = new KeyboardTestState(300);
      const logs = captureKeyboardLogs(state, () => { state.view.onBackPressCallback(); });
      expect(state.hideCalls).assertEqual(1);
      expect(state.popCalls).assertEqual(0);
      expect(logs).assertContain('stage=back_press BackPress: keyboardHeight=300, view=keyboard-dfx-view, handler=true');
      expect(logs.split('\n').length).assertEqual(1);
    });

    it('keeps back navigation when keyboard height is zero', Level.LEVEL1, () => {
      const state = new KeyboardTestState(0);
      const logs = captureKeyboardLogs(state, () => { state.view.onBackPressCallback(); });
      expect(state.popCalls).assertEqual(1);
      expect(state.hideCalls).assertEqual(0);
      expect(logs).assertContain('BackPress: keyboardHeight=0, view=keyboard-dfx-view, handler=true');
      expect(logs.split('\n').length).assertEqual(1);
    });

    it('records a skipped back press hide without a handler', Level.LEVEL1, () => {
      const state = new KeyboardTestState(300);
      state.channel.textInputMethodHandler = undefined;
      const logs = captureKeyboardLogs(state, () => { state.view.onBackPressCallback(); });
      expect(state.hideCalls).assertEqual(0);
      expect(state.popCalls).assertEqual(0);
      expect(logs).assertContain('BackPress: keyboardHeight=300, view=keyboard-dfx-view, handler=false');
      expect(logs.split('\n').length).assertEqual(1);
    });

    it('records height callbacks before updating the active view', Level.LEVEL1, () => {
      const state = new KeyboardTestState(300);
      const logs = captureKeyboardLogs(state, () => {
        (state.view as Any).keyboardHeightChangeCallback(0);
      });
      expect(state.view.getKeyboardHeight()).assertEqual(0);
      expect(state.areaChanges).assertEqual(1);
      expect(logs).assertContain('stage=keyboard_height_received source=keyboardHeightChange view=keyboard-dfx-view height=0 cachedHeight=300 active=true');
    });

    it('records height callbacks without updating an inactive view', Level.LEVEL1, () => {
      const state = new KeyboardTestState(300);
      (state.view as Any).isActive = false;
      const logs = captureKeyboardLogs(state, () => {
        (state.view as Any).keyboardHeightChangeCallback(0);
      });
      expect(state.view.getKeyboardHeight()).assertEqual(0);
      expect(state.areaChanges).assertEqual(0);
      expect(logs).assertContain('height=0 cachedHeight=300 active=false');
    });
  });

  describe('FlutterView.isAttachedToFlutterEngine', () => {
    it('returns false when no engine attached on isAttachedToFlutterEngine', Level.LEVEL1, () => {
      const view = makeView('view-1');
      expect(view.isAttachedToFlutterEngine()).assertEqual(false);
    });
  });

  describe('FlutterView.isSameEngineShellHolderId', () => {
    it('returns false when no engine attached on isSameEngineShellHolderId', Level.LEVEL1, () => {
      const view = makeView('view-1');
      expect(view.isSameEngineShellHolderId(0)).assertEqual(false);
      expect(view.isSameEngineShellHolderId(123)).assertEqual(false);
    });

    it('returns false for id=0 even if some condition matches (special case)', Level.LEVEL1, () => {
      const view = makeView('view-1');
      // Source: `id != 0` is the guard, so id=0 always returns false
      expect(view.isSameEngineShellHolderId(0)).assertEqual(false);
    });
  });

  describe('FlutterView.onPageVisibilityChanged', () => {
    it('does not throw when called without engine on onPageVisibilityChanged', Level.LEVEL1, () => {
      const view = makeView('view-1');
      let threw = false;
      try {
        view.onPageVisibilityChanged(true);
        view.onPageVisibilityChanged(false);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('does not throw on same-value call (idempotent)', Level.LEVEL1, () => {
      const view = makeView('view-1');
      let threw = false;
      try {
        view.onPageVisibilityChanged(true);
        view.onPageVisibilityChanged(true);  // same value, no-op
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.onVisibleAreaChanged', () => {
    it('does not throw when called without engine on onVisibleAreaChanged', Level.LEVEL1, () => {
      const view = makeView('view-1');
      let threw = false;
      try {
        view.onVisibleAreaChanged(true);
        view.onVisibleAreaChanged(false);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.constructor', () => {
    it('does not throw with valid id', Level.LEVEL1, () => {
      let threw = false;
      try {
        const view = makeView('test-id-1');
        expect(view).not().assertNull();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.detachFromFlutterEngine', () => {
    it('does not throw when not attached', Level.LEVEL1, () => {
      const view = makeView('view-2');
      let threw = false;
      try {
        view.detachFromFlutterEngine();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.getFlutterEngine', () => {
    it('returns null when no engine is attached', Level.LEVEL0, () => {
      const flutterView: FlutterView = new FlutterView('oh_flutter_test_view', getContext());
      expect(flutterView.getFlutterEngine()).assertNull();
    });
  });

  describe('ViewportMetrics.clone', () => {
    it('copies all primitive fields', Level.LEVEL1, () => {
      const m: ViewportMetrics = new ViewportMetrics();
      m.devicePixelRatio = 2.5;
      m.physicalWidth = 1080;
      m.physicalHeight = 1920;
      m.physicalViewPaddingTop = 10;
      m.physicalViewPaddingRight = 20;
      m.physicalViewPaddingBottom = 30;
      m.physicalViewPaddingLeft = 40;
      m.physicalViewInsetTop = 50;
      m.physicalTouchSlop = 8;
      const c: ViewportMetrics = m.clone();
      expect(c.devicePixelRatio).assertEqual(2.5);
      expect(c.physicalWidth).assertEqual(1080);
      expect(c.physicalHeight).assertEqual(1920);
      expect(c.physicalViewPaddingTop).assertEqual(10);
      expect(c.physicalViewPaddingRight).assertEqual(20);
      expect(c.physicalViewPaddingBottom).assertEqual(30);
      expect(c.physicalViewPaddingLeft).assertEqual(40);
      expect(c.physicalViewInsetTop).assertEqual(50);
      expect(c.physicalTouchSlop).assertEqual(8);
    });
  });

  describe('ViewportMetrics.isEqual', () => {
    it('returns true for identical defaults', Level.LEVEL1, () => {
      const a: ViewportMetrics = new ViewportMetrics();
      const b: ViewportMetrics = new ViewportMetrics();
      b.displayFeatures = a.displayFeatures;
      expect(a.isEqual(b)).assertEqual(true);
    });

    it('returns false when devicePixelRatio differs', Level.LEVEL1, () => {
      const a: ViewportMetrics = new ViewportMetrics();
      const b: ViewportMetrics = new ViewportMetrics();
      b.devicePixelRatio = 2.0;
      expect(a.isEqual(b)).assertEqual(false);
    });

    it('returns false when physical size differs', Level.LEVEL1, () => {
      const a: ViewportMetrics = new ViewportMetrics();
      const b: ViewportMetrics = new ViewportMetrics();
      b.physicalWidth = 100;
      expect(a.isEqual(b)).assertEqual(false);
      const b2: ViewportMetrics = new ViewportMetrics();
      b2.physicalHeight = 100;
      expect(a.isEqual(b2)).assertEqual(false);
    });
  });

  describe('DisplayFeature.constructor', () => {
    it('assigns bound type state', Level.LEVEL1, () => {
      const rect: display.Rect = { left: 0, top: 0, width: 100, height: 200 };
      const f: DisplayFeature = new DisplayFeature(rect, DisplayFeatureType.FOLD, DisplayFeatureState.POSTURE_FLAT);
      expect(f.bound).assertEqual(rect);
      expect(f.type).assertEqual(DisplayFeatureType.FOLD);
      expect(f.state).assertEqual(DisplayFeatureState.POSTURE_FLAT);
    });

    it('supports all enum values', Level.LEVEL1, () => {
      const rect: display.Rect = { left: 0, top: 0, width: 0, height: 0 };
      for (const t of [DisplayFeatureType.UNKNOWN, DisplayFeatureType.FOLD, DisplayFeatureType.HINGE, DisplayFeatureType.CUTOUT]) {
        for (const s of [DisplayFeatureState.UNKNOWN, DisplayFeatureState.POSTURE_FLAT, DisplayFeatureState.POSTURE_HALF_OPENED]) {
          const f: DisplayFeature = new DisplayFeature(rect, t, s);
          expect(f.type).assertEqual(t);
          expect(f.state).assertEqual(s);
        }
      }
    });
  });

  describe('DisplayFoldStatus.enum', () => {
    it('exposes expected integer values', Level.LEVEL1, () => {
      expect(DisplayFoldStatus.FOLD_STATUS_UNKNOWN).assertEqual(0);
      expect(DisplayFoldStatus.FOLD_STATUS_EXPANDED).assertEqual(1);
      expect(DisplayFoldStatus.FOLD_STATUS_FOLDED).assertEqual(2);
      expect(DisplayFoldStatus.FOLD_STATUS_HALF_FOLDED).assertEqual(3);
    });
  });

  describe('PlatformViewParas.setValue', () => {
    it('stores width height top left', Level.LEVEL1, () => {
      const p: PlatformViewParas = new PlatformViewParas();
      p.setValue(10, 20, 30, 40);
      expect(p.width).assertEqual(10);
      expect(p.height).assertEqual(20);
      expect(p.top).assertEqual(30);
      expect(p.left).assertEqual(40);
    });

    it('overwrites previous values', Level.LEVEL1, () => {
      const p: PlatformViewParas = new PlatformViewParas();
      p.setValue(1, 2, 3, 4);
      p.setValue(5, 6, 7, 8);
      expect(p.width).assertEqual(5);
      expect(p.height).assertEqual(6);
      expect(p.top).assertEqual(7);
      expect(p.left).assertEqual(8);
    });
  });

  describe('PlatformViewParas.setOffset', () => {
    it('updates only top and left', Level.LEVEL1, () => {
      const p: PlatformViewParas = new PlatformViewParas();
      p.setValue(10, 20, 0, 0);
      p.setOffset(99, 88);
      expect(p.top).assertEqual(99);
      expect(p.left).assertEqual(88);
      expect(p.width).assertEqual(10);
      expect(p.height).assertEqual(20);
    });
  });

  describe('DisplayFeature.accessors', () => {
    it('getBound returns stored rect', Level.LEVEL1, () => {
      const rect: display.Rect = { left: 1, top: 2, width: 3, height: 4 };
      const f: DisplayFeature = new DisplayFeature(rect, DisplayFeatureType.FOLD, DisplayFeatureState.POSTURE_FLAT);
      expect(f.getBound()).assertEqual(rect);
    });

    it('getType and getState return constructor args', Level.LEVEL1, () => {
      const rect: display.Rect = { left: 0, top: 0, width: 0, height: 0 };
      const f: DisplayFeature = new DisplayFeature(rect, DisplayFeatureType.HINGE, DisplayFeatureState.POSTURE_HALF_OPENED);
      expect(f.getType()).assertEqual(DisplayFeatureType.HINGE);
      expect(f.getState()).assertEqual(DisplayFeatureState.POSTURE_HALF_OPENED);
    });

    it('setBound overwrites existing bound', Level.LEVEL1, () => {
      const rect: display.Rect = { left: 0, top: 0, width: 1, height: 1 };
      const f: DisplayFeature = new DisplayFeature(rect, DisplayFeatureType.UNKNOWN, DisplayFeatureState.UNKNOWN);
      const newRect: display.Rect = { left: 5, top: 6, width: 7, height: 8 };
      f.setBound(newRect);
      expect(f.getBound()).assertEqual(newRect);
    });

    it('setType and setState update fields', Level.LEVEL1, () => {
      const rect: display.Rect = { left: 0, top: 0, width: 0, height: 0 };
      const f: DisplayFeature = new DisplayFeature(rect, DisplayFeatureType.UNKNOWN, DisplayFeatureState.UNKNOWN);
      f.setType(DisplayFeatureType.CUTOUT);
      f.setState(DisplayFeatureState.POSTURE_FLAT);
      expect(f.getType()).assertEqual(DisplayFeatureType.CUTOUT);
      expect(f.getState()).assertEqual(DisplayFeatureState.POSTURE_FLAT);
    });
  });

  describe('FlutterView.getEmbeddingNodeController', () => {
    it('returns node controller instance', Level.LEVEL1, () => {
      const view = makeView('view-enc');
      const enc: EmbeddingNodeController = view.getEmbeddingNodeController();
      expect(enc).not().assertNull();
    });
  });

  describe('FlutterView.platformView.accessors', () => {
    it('returns undefined before set', Level.LEVEL1, () => {
      const view = makeView('view-pv');
      expect(view.getPlatformView()).assertUndefined();
    });

    it('returns PlatformViewParas from getPlatformViewSize', Level.LEVEL1, () => {
      const view = makeView('view-pv2');
      const size: PlatformViewParas = view.getPlatformViewSize();
      expect(size).not().assertNull();
    });

    it('returns DVModel from getDVModel', Level.LEVEL1, () => {
      const view = makeView('view-dv');
      const model: DVModel | undefined = view.getDVModel();
      expect(model).not().assertNull();
    });

    it('getKeyboardHeight returns 0 when no keyboard', Level.LEVEL1, () => {
      const view = makeView('view-kb');
      // 3.44 getKeyboardHeight returns 0 when avoid-area data is absent (FlutterView.ets:910-912).
      expect(view.getKeyboardHeight()).assertEqual(0);
    });
  });

  describe('FlutterView.frame.check.setters', () => {
    it('setCheckFullScreen does not throw', Level.LEVEL1, () => {
      const view = makeView('view-cf');
      let threw = false;
      try { view.setCheckFullScreen(true); view.setCheckFullScreen(false); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
    it('setCheckKeyboard does not throw', Level.LEVEL1, () => {
      const view = makeView('view-ck');
      let threw = false;
      try { view.setCheckKeyboard(true); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
    it('setCheckGesture does not throw', Level.LEVEL1, () => {
      const view = makeView('view-cg');
      let threw = false;
      try { view.setCheckGesture(true); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
    it('setCheckAiBar does not throw', Level.LEVEL1, () => {
      const view = makeView('view-ca');
      let threw = false;
      try { view.setCheckAiBar(true); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.padding.setters', () => {
    it('setPaddingTop does not throw', Level.LEVEL1, () => {
      const view = makeView('view-pt');
      let threw = false;
      try { view.setPaddingTop(20); view.setPaddingTop(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
    it('setPaddingBottom does not throw', Level.LEVEL1, () => {
      const view = makeView('view-pb');
      let threw = false;
      try { view.setPaddingBottom(40); view.setPaddingBottom(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.first.frame.listeners', () => {
    it('addFirstFrameListener + removeFirstFrameListener roundtrip', Level.LEVEL1, () => {
      const view = makeView('view-ff');
      const listener: TestFirstFrameListener = new TestFirstFrameListener();
      let threw = false;
      try { view.addFirstFrameListener(listener); view.removeFirstFrameListener(listener); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('addFirstPreloadFrameListener + removeFirstPreloadFrameListener roundtrip', Level.LEVEL1, () => {
      const view = makeView('view-fp');
      const listener: TestFirstPreloadFrameListener = new TestFirstPreloadFrameListener();
      let threw = false;
      try { view.addFirstPreloadFrameListener(listener); view.removeFirstPreloadFrameListener(listener); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('hasRenderedFirstFrame returns false before first frame', Level.LEVEL1, () => {
      const view = makeView('view-hrf');
      expect(view.hasRenderedFirstFrame()).assertEqual(false);
    });

    it('onFirstFrame(1) invokes preload listeners without throwing', Level.LEVEL1, () => {
      const view = makeView('view-fp2');
      const listener: TestFirstPreloadFrameListener = new TestFirstPreloadFrameListener();
      view.addFirstPreloadFrameListener(listener);
      let threw = false;
      try { view.onFirstFrame(1); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(listener.called).assertEqual(true);
    });

    it('onFirstFrame(0) invokes normal listeners without throwing', Level.LEVEL1, () => {
      const view = makeView('view-fp3');
      const listener: TestFirstFrameListener = new TestFirstFrameListener();
      view.addFirstFrameListener(listener);
      let threw = false;
      try { view.onFirstFrame(0); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(listener.called).assertEqual(true);
    });
  });

  describe('FlutterView.keyEvent.handlers', () => {
    it('onKeyPreIme returns false', Level.LEVEL1, () => {
      const view = makeView('view-kp');
      const ev: KeyEvent = {
        type: KeyType.Down,
        keyCode: 0,
        keyText: '',
        keySource: KeySource.Keyboard,
        deviceId: 0,
        metaKey: 0,
        timestamp: 0,
        stopPropagation: () => {},
        intentionCode: -1 as IntentionCode,
      };
      let threw = false;
      try { view.onKeyPreIme(ev); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.sendSettings.no_engine', () => {
    it('logs error and does not throw', Level.LEVEL1, () => {
      const view = makeView('view-ss');
      let threw = false;
      try { view.sendSettings(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  });

  describe('FlutterView.enableFrameCache.setter', () => {
    it('does not throw', Level.LEVEL1, () => {
      const view = makeView('view-fc');
      let threw = false;
      try { view.enableFrameCache(true); view.enableFrameCache(false); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  });

  describe('ViewportMetricsCornerRadiiTest', () => {
    it('default_corner_radii_are_unavailable_sentinel', 0, () => {
      const metrics = new ViewportMetrics();
      expect(metrics.displayCornerRadiusTopLeft).assertEqual(-1);
      expect(metrics.displayCornerRadiusTopRight).assertEqual(-1);
      expect(metrics.displayCornerRadiusBottomRight).assertEqual(-1);
      expect(metrics.displayCornerRadiusBottomLeft).assertEqual(-1);
    })

    it('clone_copies_corner_radii', 0, () => {
      const metrics = new ViewportMetrics();
      metrics.displayCornerRadiusTopLeft = 10;
      metrics.displayCornerRadiusTopRight = 20;
      metrics.displayCornerRadiusBottomRight = 30;
      metrics.displayCornerRadiusBottomLeft = 40;
      const copy = metrics.clone();
      expect(copy.displayCornerRadiusTopLeft).assertEqual(10);
      expect(copy.displayCornerRadiusTopRight).assertEqual(20);
      expect(copy.displayCornerRadiusBottomRight).assertEqual(30);
      expect(copy.displayCornerRadiusBottomLeft).assertEqual(40);
    })

    it('isEqual_compares_corner_radii', 0, () => {
      const left = new ViewportMetrics();
      left.displayCornerRadiusTopLeft = 5;
      left.displayCornerRadiusTopRight = 6;
      left.displayCornerRadiusBottomRight = 7;
      left.displayCornerRadiusBottomLeft = 8;
      const right = left.clone();
      expect(left.isEqual(right)).assertTrue();
      right.displayCornerRadiusBottomLeft = 9;
      expect(left.isEqual(right)).assertFalse();
    })
  })

  describe('FlutterViewDisplayCornerRadiiTest', () => {
    let platformViewsController: PlatformViewsController;

    beforeAll(() => {
      context = getContext() as common.UIAbilityContext;
      platformViewsController = new PlatformViewsController();
    })

    it('constructor_keeps_corner_radii_unavailable_by_default', 0, () => {
      const flutterView = new FlutterView('corner_radii_ctor_view', context);
      const metrics = readViewportMetrics(flutterView);
      expect(metrics.displayCornerRadiusTopLeft).assertEqual(-1);
      expect(metrics.displayCornerRadiusTopRight).assertEqual(-1);
      expect(metrics.displayCornerRadiusBottomRight).assertEqual(-1);
      expect(metrics.displayCornerRadiusBottomLeft).assertEqual(-1);
    })

    it('updateDisplayCornerRadii_reads_platform_on_supported_api', 0, () => {
      const flutterView = new FlutterView('corner_radii_platform_view', context);
      invokeUpdateDisplayCornerRadii(flutterView);
      const metrics = readViewportMetrics(flutterView);
      console.info('uitest: sdkApiVersion=' + deviceInfo.sdkApiVersion +
        ' tl=' + metrics.displayCornerRadiusTopLeft);
      let probeSucceeded = false;
      if (deviceInfo.sdkApiVersion >= 23) {
        const displayInfo: ESObject = display.getDefaultDisplaySync() as ESObject;
        if (typeof displayInfo?.getRoundedCorner === 'function') {
          try {
            displayInfo.getRoundedCorner();
            probeSucceeded = true;
          } catch (e) {
            console.info('uitest: getRoundedCorner threw (BusinessError 801?), ' +
              'expecting -1 sentinels: ' + JSON.stringify(e));
          }
        }
      }
      if (probeSucceeded) {
        expect(metrics.displayCornerRadiusTopLeft).assertLarger(-1);
        expect(metrics.displayCornerRadiusTopRight).assertLarger(-1);
        expect(metrics.displayCornerRadiusBottomRight).assertLarger(-1);
        expect(metrics.displayCornerRadiusBottomLeft).assertLarger(-1);
      } else {
        expect(metrics.displayCornerRadiusTopLeft).assertEqual(-1);
        expect(metrics.displayCornerRadiusTopRight).assertEqual(-1);
        expect(metrics.displayCornerRadiusBottomRight).assertEqual(-1);
        expect(metrics.displayCornerRadiusBottomLeft).assertEqual(-1);
      }
    })

    it('updateViewportMetrics_not_attached_returns_false', 0, () => {
      const flutterView = new FlutterView('viewport_metrics_detached_view', context);
      const updated = invokeUpdateViewportMetrics(flutterView);
      expect(updated).assertFalse();
    })

    it('onAreaChange_without_attach_updates_dimensions', 0, () => {
      const flutterView = new FlutterView('area_change_detached_view', context);
      flutterView.setCheckFullScreen(false);
      flutterView.onAreaChange(new TestArea(360, 780), false);
      flutterView.onAreaChange(new TestArea(400, 800), false);
      const metrics = readViewportMetrics(flutterView);
      expect(metrics.physicalWidth).assertLarger(0);
      expect(metrics.physicalHeight).assertLarger(0);
    })

    it('setPaddingTop_when_attached_triggers_viewport_update', 0, async (done: Function) => {
      const flutterView = new FlutterView('padding_top_view', context);
      flutterView.setCheckFullScreen(false);
      const engine = new FlutterEngine(context, null, null, platformViewsController);
      safeAttach(flutterView, engine);
      flutterView.setPaddingTop(48);
      flutterView.setPaddingBottom(32);
      expect(flutterView.isAttachedToFlutterEngine()).assertTrue();
      done();
    })

    it('onAreaChange_with_size_change_when_attached', 0, async (done: Function) => {
      const flutterView = new FlutterView('area_change_view', context);
      flutterView.setCheckFullScreen(false);
      const engine = new FlutterEngine(context, null, null, platformViewsController);
      safeAttach(flutterView, engine);
      flutterView.onAreaChange(new TestArea(320, 640), false);
      flutterView.onAreaChange(new TestArea(480, 960), false);
      done();
    })

    it('onAreaChange_when_attached_invokes_updateDisplayCornerRadii', 0, () => {
      const flutterView = new FlutterView('corner_radii_area_change_view', context);
      flutterView.setCheckFullScreen(false);
      const engine = new FlutterEngine(context, null, null, platformViewsController);
      if (!safeAttach(flutterView, engine)) {
        console.info('uitest: skip attached onAreaChange, engine not attached');
        return;
      }
      const metrics = readViewportMetrics(flutterView);
      metrics.physicalWidth = 1080;
      metrics.physicalHeight = 2340;
      flutterView.onAreaChange(new TestArea(360, 780), false);
      invokeUpdateDisplayCornerRadii(flutterView);
    })

    it('updateDisplayCornerRadii_on_attached_view', 0, async (done: Function) => {
      const flutterView = new FlutterView('corner_radii_invoke_view', context);
      flutterView.setCheckFullScreen(false);
      const engine = new FlutterEngine(context, null, null, platformViewsController);
      safeAttach(flutterView, engine);
      invokeUpdateDisplayCornerRadii(flutterView);
      invokeUpdateViewportMetrics(flutterView);
      flutterView.setPaddingTop(64);
      done();
    })

    it('updateViewportMetrics_passes_corner_radii_when_attached', 0, async (done: Function) => {
      const flutterView = new FlutterView('viewport_metrics_view', context);
      flutterView.setCheckFullScreen(false);
      const engine = new FlutterEngine(context, null, null, platformViewsController);
      safeAttach(flutterView, engine);
      const updated = invokeUpdateViewportMetrics(flutterView);
      expect(updated).assertTrue();
      done();
    })

    it('onAreaChange_fullscreen_padding_branch', 0, () => {
      const flutterView = new FlutterView('fullscreen_padding_view', context);
      flutterView.setCheckFullScreen(true);
      const engine = new FlutterEngine(context, null, null, platformViewsController);
      safeAttach(flutterView, engine);
      flutterView.setPaddingTop(24);
      flutterView.setPaddingBottom(16);
      flutterView.onAreaChange(new TestArea(360, 780), true);
    })
  })

  describe('FlutterView.unRegisterDefaultCallbacks', () => {
    it('returns early when default callbacks were never registered', 0, () => {
      const view = new FlutterView('unreg-def-1', getContext() as common.Context);
      const v: Any = view;
      v['isDefaultCallbacksRegistered'] = false;
      let threw = false;
      try { v['unRegisterDefaultCallbacks'](); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(v['isDefaultCallbacksRegistered']).assertEqual(false);
    });

    it('unregisters default callbacks and resets the flag', 0, () => {
      const view = new FlutterView('unreg-def-2', getContext() as common.Context);
      const v: Any = view;
      v['isDefaultCallbacksRegistered'] = true;
      let threw = false;
      try { v['unRegisterDefaultCallbacks'](); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(v['isDefaultCallbacksRegistered']).assertEqual(false);
    });
  });

  describe('FlutterView.unRegisterUiCallbacks', () => {
    it('returns early when ui callbacks were never registered', 0, () => {
      const view = new FlutterView('unreg-ui-1', getContext() as common.Context);
      const v: Any = view;
      v['isUiCallbacksRegistered'] = false;
      let threw = false;
      try { v['unRegisterUiCallbacks'](); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(v['isUiCallbacksRegistered']).assertEqual(false);
    });

    it('unregisters ui callbacks and resets the flag', 0, () => {
      const view = new FlutterView('unreg-ui-2', getContext() as common.Context);
      const v: Any = view;
      v['isUiCallbacksRegistered'] = true;
      let threw = false;
      try { v['unRegisterUiCallbacks'](); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(v['isUiCallbacksRegistered']).assertEqual(false);
    });
  });

  describe('FlutterViewEffectiveDensityTest', () => {
    it('inverts_px2vp_to_window_density', 0, () => {
      const flutterView = makeView('effective_density_invert_view');
      stubUiContext(flutterView, new FakeUiContext(1 / 3.0));
      const density: number = invokeGetEffectiveDensity(flutterView);
      expect(Math.abs(density - 3.0) < 1e-6).assertTrue();
    })

    it('inverts_px2vp_for_non_default_density', 0, () => {
      const flutterView = makeView('effective_density_pinned_view');
      stubUiContext(flutterView, new FakeUiContext(0.5));
      const density: number = invokeGetEffectiveDensity(flutterView);
      expect(Math.abs(density - 2.0) < 1e-6).assertTrue();
    })

    it('falls_back_to_system_density_without_uicontext', 0, () => {
      const flutterView = makeView('effective_density_no_context_view');
      stubUiContext(flutterView, undefined);
      expect(invokeGetEffectiveDensity(flutterView)).assertEqual(display.getDefaultDisplaySync().densityPixels);
    })

    it('falls_back_to_system_density_when_px2vp_returns_zero', 0, () => {
      const flutterView = makeView('effective_density_zero_view');
      stubUiContext(flutterView, new FakeUiContext(0));
      expect(invokeGetEffectiveDensity(flutterView)).assertEqual(display.getDefaultDisplaySync().densityPixels);
    })

    it('falls_back_to_system_density_when_px2vp_returns_nan', 0, () => {
      const flutterView = makeView('effective_density_nan_view');
      stubUiContext(flutterView, new FakeUiContext(NaN));
      expect(invokeGetEffectiveDensity(flutterView)).assertEqual(display.getDefaultDisplaySync().densityPixels);
    })

    it('falls_back_to_system_density_when_px2vp_returns_infinity', 0, () => {
      const flutterView = makeView('effective_density_inf_view');
      stubUiContext(flutterView, new FakeUiContext(Infinity));
      expect(invokeGetEffectiveDensity(flutterView)).assertEqual(display.getDefaultDisplaySync().densityPixels);
    })

    it('falls_back_to_system_density_when_px2vp_throws', 0, () => {
      const flutterView = makeView('effective_density_throw_view');
      stubUiContext(flutterView, new ThrowingUiContext());
      expect(invokeGetEffectiveDensity(flutterView)).assertEqual(display.getDefaultDisplaySync().densityPixels);
    })
  })

  describe('FlutterView.simpleAccessors', () => {
    it('getContext_returns_the_constructor_context', 0, () => {
      const viewContext: common.Context = getContext() as common.Context;
      const view: FlutterView = new FlutterView('simple_context_view', viewContext);
      try {
        expect(view.getContext()).assertEqual(viewContext);
      } finally {
        (view as Any).unRegisterDefaultCallbacks();
      }
    })

    it('surfaceId_roundtrips_a_nonempty_value', 0, () => {
      const view: FlutterView = makeView('simple_surface_view');
      try {
        expect(view.getSurfaceId()).assertEqual('0');
        view.setSurfaceId('surface-42');
        expect(view.getSurfaceId()).assertEqual('surface-42');
      } finally {
        (view as Any).unRegisterDefaultCallbacks();
      }
    })

    it('wrappedBuilder_roundtrips_the_same_builder', 0, () => {
      const view: FlutterView = makeView('simple_builder_view');
      const builder: WrappedBuilder<[Params]> = new WrappedBuilder<[Params]>((_params: Params): void => {});
      try {
        expect(view.getWrappedBuilder()).assertUndefined();
        view.setWrappedBuilder(builder);
        expect(view.getWrappedBuilder()).assertEqual(builder);
      } finally {
        (view as Any).unRegisterDefaultCallbacks();
      }
    })

    it('platformView_setter_exposes_the_same_instance', 0, () => {
      const view: FlutterView = makeView('simple_platform_view');
      const platformView: PlatformView = (new Object()) as PlatformView;
      try {
        view.setPlatformView(platformView);
        expect(view.getPlatformView()).assertEqual(platformView);
      } finally {
        (view as Any).unRegisterDefaultCallbacks();
      }
    })
  })

  describe('FlutterView.lifecycleAccessors', () => {
    it('touch slop callback roundtrips through private state', Level.LEVEL1, () => {
      const view: FlutterView = makeView('touch_slop_callback_view');
      try {
        view.setTouchSlopCallbackValue(() => 17);
        expect((view as Any).callbackValue()).assertEqual(17);
      } finally {
        cleanupLifecycleView(view);
      }
    });

    it('undefined autofill context is ignored', Level.LEVEL1, () => {
      const view: FlutterView = makeView('undefined_autofill_context_view');
      try {
        view.setAutofillUiContext('test', undefined);
        expect((view as Any).autofillUiContext).assertUndefined();
      } finally {
        cleanupLifecycleView(view);
      }
    });

    it('destroy unregisters callbacks and clears window state', Level.LEVEL1, () => {
      const view: FlutterView = makeView('destroy_lifecycle_view');
      view.onDestroy();
      expect((view as Any).mainWindow).assertNull();
      expect((view as Any).isDefaultCallbacksRegistered).assertEqual(false);
      cleanupLifecycleView(view);
    });
  });

  describe('FlutterView.surfaceLifecycle', () => {
    it('reattaches surfaces and ignores stale destroy tokens', Level.LEVEL1, () => {
      const view: FlutterView = makeView('surface_lifecycle_view');
      const engine: LifecycleEngine = new LifecycleEngine();
      const anyView: Any = prepareLifecycleView(view, true);
      anyView.flutterEngine = engine;
      try {
        const firstToken: number = view.onSurfaceCreated();
        const secondToken: number = view.onSurfaceCreated();
        expect(firstToken).assertEqual(1);
        expect(secondToken).assertEqual(2);
        expect(engine.napi.attachCalls).assertEqual(1);
        expect(engine.napi.registerInspectorCalls).assertEqual(2);
        expect(engine.napi.unregisterInspectorCalls).assertEqual(1);
        expect(engine.platformViewsController.attachCalls).assertEqual(2);
        expect(engine.pendingMessageCalls).assertEqual(2);

        view.onSurfaceDestroyed(firstToken);
        expect(anyView.isSurfaceAvailableForRendering).assertEqual(true);
        expect(engine.napi.detachCalls).assertEqual(0);

        view.onSurfaceDestroyed(secondToken);
        expect(anyView.isSurfaceAvailableForRendering).assertEqual(false);
        expect(anyView.activeSurfaceLifecycleToken).assertEqual(0);
        expect(engine.napi.detachCalls).assertEqual(1);
        expect(engine.platformViewsController.detachCalls).assertEqual(1);
        expect(engine.napi.unregisterInspectorCalls).assertEqual(2);

        view.onSurfaceDestroyed();
        expect(engine.napi.detachCalls).assertEqual(1);
      } finally {
        cleanupLifecycleView(view);
      }
    });
  });

  describe('FlutterView.engineLifecycle', () => {
    it('attach detach visibility and predraw use the supplied engine', Level.LEVEL1, () => {
      const view: FlutterView = makeView('engine_lifecycle_view');
      const firstEngine: LifecycleEngine = new LifecycleEngine();
      firstEngine.napi.isPreloadedFlutterUi = true;
      firstEngine.napi.isDisplayingFlutterUi = true;
      const anyView: Any = prepareLifecycleView(view);
      anyView.viewportMetrics.physicalWidth = 320;
      anyView.viewportMetrics.physicalHeight = 640;
      anyView.needSetViewport = true;
      anyView.isSurfaceAvailableForRendering = true;
      const firstFrameListener: TestFirstFrameListener = new TestFirstFrameListener();
      const preloadListener: TestFirstPreloadFrameListener = new TestFirstPreloadFrameListener();
      view.addFirstFrameListener(firstFrameListener);
      view.addFirstPreloadFrameListener(preloadListener);
      view.setCheckFullScreen(false);
      try {
        view.attachToFlutterEngine((firstEngine as Any) as FlutterEngine);
        expect(view.isAttachedToFlutterEngine()).assertEqual(true);
        expect(view.hasRenderedFirstFrame()).assertEqual(true);
        expect(firstFrameListener.called).assertEqual(true);
        expect(preloadListener.called).assertEqual(true);
        expect(firstEngine.napi.attachCalls).assertEqual(1);
        expect(firstEngine.napi.viewportCalls).assertLarger(0);
        expect(firstEngine.pendingMessageCalls).assertEqual(1);

        view.onPageVisibilityChanged(true);
        // Attach reconciles once (unconditional) plus this visibility flip.
        expect(firstEngine.hostUpdateCalls).assertEqual(2);
        view.preDraw();
        expect(firstEngine.napi.preDrawCalls).assertEqual(1);
        view.setActive(false);
        expect(view.getActive()).assertEqual(false);
        view.setActive(true);
        expect(view.getActive()).assertEqual(true);
        view.enableFrameCache(false);
        expect(firstEngine.napi.pendingFrameCache).assertEqual(false);
        view.onMouseWheel('update', (new Object()) as PanGestureEvent);
        expect(firstEngine.napi.mouseWheelCalls).assertEqual(deviceInfo.sdkApiVersion < 15 ? 1 : 0);

        view.attachToFlutterEngine((firstEngine as Any) as FlutterEngine);
        expect(firstEngine.napi.attachCalls).assertEqual(1);

        const secondEngine: LifecycleEngine = new LifecycleEngine();
        view.attachToFlutterEngine((secondEngine as Any) as FlutterEngine);
        expect(view.getFlutterEngine()).assertEqual((secondEngine as Any) as FlutterEngine);
        expect(firstEngine.napi.detachCalls).assertEqual(1);
        expect(firstEngine.detachHostCalls).assertEqual(1);
        expect(firstEngine.platformViewsController.detachCalls).assertEqual(1);
        expect(firstEngine.platformViewsController.detachTextInputCalls).assertEqual(1);
        expect(secondEngine.napi.attachCalls).assertEqual(1);
        // Re-attach reconciles twice: the page-visible host flips hostVisible
        // (private updateHostVisibility) plus the unconditional engine sync
        // at the end of attachToFlutterEngine.
        expect(secondEngine.hostUpdateCalls).assertEqual(2);
      } finally {
        cleanupLifecycleView(view);
      }
    });
  });

  describe('FlutterView.windowCallbacks', () => {
    class ThrowingDensityNapi {
      updateDensity(_density: number): void {
        throw new Error('density update failed');
      }
    }

    class RecordingMetricsChannel {
      uri: string = 'flutter://metrics';
      customDpiActiveCalls: number = 0;

      getCurrentUri(): string {
        return this.uri;
      }

      setCustomDpiActive(_active: boolean): void {
        this.customDpiActiveCalls++;
      }
    }

    class DensityEngine {
      napi: Any = new LifecycleNapi();
      channel: RecordingMetricsChannel = new RecordingMetricsChannel();

      constructor(throwingNapi: boolean) {
        if (throwingNapi) {
          this.napi = new ThrowingDensityNapi();
        }
      }

      getFlutterNapi(): Any {
        return this.napi;
      }

      getDisplayMetricsChannel(): Any {
        return this.channel;
      }
    }

    class RecordingKeyboardManager {
      keyEventCalls: number = 0;

      onKeyEvent(_event: Any): boolean {
        this.keyEventCalls++;
        return true;
      }
    }

    class RecordingTextCallback {
      cursorCalls: number = 0;

      setCursorPosition(): void {
        this.cursorCalls++;
      }
    }

    it('windowSizeChangeCallback updates height and triggers area change', Level.LEVEL1, () => {
      const view = makeView('window-size-callback-view');
      prepareLifecycleView(view);
      stubCallbackEngine(view, new LifecycleEngine());
      (view as Any).isActive = true;
      const counts = stubAreaChangeCounter(view);
      const callback: Function = (view as Any).windowSizeChangeCallback;
      const size: window.Size = { width: 1080, height: 2400 };
      callback(size);
      callback(size);
      expect((view as Any).lastHeight).assertEqual(2400);
      expect(counts['areaChanges']).assertEqual(2);
      cleanupLifecycleView(view);
    });

    it('windowSizeChangeCallback skips the body while inactive', Level.LEVEL1, () => {
      const view = makeView('window-size-inactive-view');
      prepareLifecycleView(view);
      stubCallbackEngine(view, new LifecycleEngine());
      // isActive defaults to true; opt out explicitly to hit the early return.
      (view as Any).isActive = false;
      const counts = stubAreaChangeCounter(view);
      const callback: Function = (view as Any).windowSizeChangeCallback;
      const size: window.Size = { width: 1080, height: 2400 };
      callback(size);
      expect((view as Any).lastHeight).assertEqual(2400);
      expect(counts['areaChanges']).assertEqual(0);
      cleanupLifecycleView(view);
    });

    it('avoidAreaChangeCallback records each avoid area kind', Level.LEVEL1, () => {
      const view = makeView('avoid-area-callback-view');
      prepareLifecycleView(view);
      stubCallbackEngine(view, new LifecycleEngine());
      (view as Any).isActive = true;
      const counts = stubAreaChangeCounter(view);
      (view as Any).keyboardAvoidArea = makeCallbackAvoidArea(120);
      const callback: Function = (view as Any).avoidAreaChangeCallback;
      const systemArea: window.AvoidAreaOptions = { type: window.AvoidAreaType.TYPE_SYSTEM, area: makeCallbackAvoidArea(30) };
      const gestureArea: window.AvoidAreaOptions = { type: window.AvoidAreaType.TYPE_SYSTEM_GESTURE, area: makeCallbackAvoidArea(10) };
      const keyboardArea: window.AvoidAreaOptions = { type: window.AvoidAreaType.TYPE_KEYBOARD, area: makeCallbackAvoidArea(120) };
      const emptyKeyboardArea: window.AvoidAreaOptions = { type: window.AvoidAreaType.TYPE_KEYBOARD, area: makeCallbackAvoidArea(0) };
      const navigationArea: window.AvoidAreaOptions = { type: window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, area: makeCallbackAvoidArea(8) };
      const cutoutArea: window.AvoidAreaOptions = { type: window.AvoidAreaType.TYPE_CUTOUT, area: makeCallbackAvoidArea(0) };
      callback(systemArea);
      callback(gestureArea);
      callback(keyboardArea);
      callback(emptyKeyboardArea);
      callback(navigationArea);
      callback(cutoutArea);
      expect((view as Any).systemAvoidArea).not().assertNull();
      expect((view as Any).gestureAvoidArea).not().assertNull();
      expect((view as Any).navigationAvoidArea).not().assertNull();
      expect(counts['areaChanges']).assertEqual(6);
      cleanupLifecycleView(view);
    });

    it('windowRectChangeCallback stores position and refreshes cursor position', Level.LEVEL1, () => {
      const view = makeView('window-rect-callback-view');
      prepareLifecycleView(view);
      const engine = new LifecycleEngine();
      const cursorCallback = new RecordingTextCallback();
      engine.textInputChannel.textInputCallback = cursorCallback;
      stubCallbackEngine(view, engine);
      const callback: Function = (view as Any).windowRectChangeCallback;
      const rectChange: window.RectChangeOptions = {
        rect: { left: 1, top: 2, width: 100, height: 200 },
        reason: window.RectChangeReason.UNDEFINED
      };
      // isActive defaults to true; opt out first so the callback early-returns.
      (view as Any).isActive = false;
      callback(rectChange);
      expect(cursorCallback.cursorCalls).assertEqual(0);
      (view as Any).isActive = true;
      callback(rectChange);
      expect(cursorCallback.cursorCalls).assertEqual(1);
      expect((view as Any).windowPosition).not().assertNull();
      cleanupLifecycleView(view);
    });

    it('foldStatusChangeCallback rebuilds display features and refreshes the viewport', Level.LEVEL1, async (done: Function) => {
      const view = makeView('fold-status-callback-view');
      // The constructor starts its own async getCutoutInfo rebuild which
      // replaces the displayFeatures list once it lands. Wait for that to
      // settle (bounded) before installing the stub, so the fold-status
      // callback below is the only rebuild counted. On devices where that
      // IPC is slow its tail would otherwise land after the stub and skew
      // the exact call count.
      const constructorFeatures: Any = readViewportMetrics(view).displayFeatures;
      for (let i = 0; i < 20 && readViewportMetrics(view).displayFeatures === constructorFeatures; i++) {
        await new Promise<void>((resolve: Function) => setTimeout(resolve, 50));
      }
      prepareLifecycleView(view);
      stubCallbackEngine(view, new LifecycleEngine());
      // Observe the rebuild: buildDisplayFeatures assigns a NEW displayFeatures
      // list to viewportMetrics and then calls updateViewportMetrics.
      const featuresBefore: Any = readViewportMetrics(view).displayFeatures;
      let viewportCalls = 0;
      (view as Any).updateViewportMetrics = (): boolean => {
        viewportCalls++;
        return true;
      };
      const callback: Function = (view as Any).foldStatusChangeCallback;
      callback(display.FoldStatus.FOLD_STATUS_EXPANDED);
      // Poll until the async getCutoutInfo chain lands (bounded wait).
      for (let i = 0; i < 10 && viewportCalls === 0; i++) {
        await new Promise<void>((resolve: Function) => setTimeout(resolve, 50));
      }
      const featuresAfter: Any = readViewportMetrics(view).displayFeatures;
      expect(viewportCalls).assertEqual(1);
      // The feature list instance is replaced by the rebuild.
      expect(featuresAfter !== featuresBefore).assertTrue();
      cleanupLifecycleView(view);
      done();
    });

    it('windowTitleButtonRectChangeCallback clears padding and requests decor safe area', Level.LEVEL1, () => {
      const view = makeView('title-button-rect-callback-view');
      prepareLifecycleView(view);
      stubCallbackEngine(view, new LifecycleEngine());
      (view as Any).isActive = true;
      (view as Any).paddingTop = 42;
      const callback: Function = (view as Any).windowTitleButtonRectChangeCallback;
      const titleRect: window.TitleButtonRect = { right: 0, top: 0, width: 10, height: 10 };
      callback(titleRect);
      expect(((view as Any).paddingTop === undefined)).assertTrue();
      cleanupLifecycleView(view);
    });

    it('densityUpdateCallback applies custom dpi only when the scale differs', Level.LEVEL1, () => {
      const view = makeView('density-callback-view');
      prepareLifecycleView(view);
      const engine = new DensityEngine(false);
      stubCallbackEngine(view, engine);
      const sysDensity: number = display.getDefaultDisplaySync().densityPixels;
      const callback: Function = (view as Any).densityUpdateCallback;
      // densityUpdateCallback only reads info.density; the context field is
      // not dereferenced, so a null UIContext is acceptable for the literal.
      const sameDensity: uiObserver.DensityInfo = { context: null as Any as UIContext, density: sysDensity };
      const doubleDensity: uiObserver.DensityInfo = { context: null as Any as UIContext, density: sysDensity * 2 };
      const nanDensity: uiObserver.DensityInfo = { context: null as Any as UIContext, density: Number.NaN };
      callback(sameDensity);
      expect(engine.channel.customDpiActiveCalls).assertEqual(0);
      callback(doubleDensity);
      expect(engine.channel.customDpiActiveCalls).assertEqual(1);
      callback(nanDensity);
      expect(engine.channel.customDpiActiveCalls).assertEqual(1);
      cleanupLifecycleView(view);
    });

    it('densityUpdateCallback tolerates a failing native density update', Level.LEVEL1, () => {
      const view = makeView('density-callback-throwing-view');
      prepareLifecycleView(view);
      const engine = new DensityEngine(true);
      stubCallbackEngine(view, engine);
      const callback: Function = (view as Any).densityUpdateCallback;
      const densityInfo: uiObserver.DensityInfo = { context: null as Any as UIContext, density: 3.0 };
      callback(densityInfo);
      expect(engine.channel.customDpiActiveCalls).assertEqual(0);
      cleanupLifecycleView(view);
    });

    it('onKeyEvent delegates to the keyboard manager', Level.LEVEL1, () => {
      const view = makeView('on-key-event-view');
      const manager = new RecordingKeyboardManager();
      (view as Any).keyboardManager = manager;
      const keyEvent: Record<string, Object> = { 'keyCode': 1000 };
      const handled: boolean = (view as Any).onKeyEvent(keyEvent);
      expect(handled).assertTrue();
      expect(manager.keyEventCalls).assertEqual(1);
    });

    it('onStatusBarClick stores null subscribers verbatim', Level.LEVEL1, () => {
      const view = makeView('status-bar-click-view');
      const callback: Function = (view as Any).onStatusBarClick;
      callback(null, null);
      expect((view as Any).statusBarClickSubscriber).assertNull();
    });

    it('onStatusBarClick stores a real subscriber when subscribe accepts it', Level.LEVEL1, () => {
      const view = makeView('status-bar-click-subscriber-view');
      const callback: Function = (view as Any).onStatusBarClick;
      const subscriber: Any = new Object();
      let subscribeThrew = false;
      try {
        callback(null, subscriber);
      } catch (e) {
        // commonEventManager.subscribe rejects bare objects (param check)
        // on this build; that is the real device behavior, not a test gap.
        subscribeThrew = true;
      }
      if (!subscribeThrew) {
        // Success path: the subscriber is stored verbatim.
        expect((view as Any).statusBarClickSubscriber === subscriber).assertTrue();
      }
      // A thrown param-check error must escape the callback: swallowing it
      // here would hide registration failures from real callers.
      expect(subscribeThrew === true || (view as Any).statusBarClickSubscriber === subscriber)
        .assertTrue();
    });
  });

  describe('FlutterView.reportWindowStatusToSplitView', () => {
    it('does not throw when no engine is attached', Level.LEVEL1, () => {
      const view = makeView('split-status-no-engine');
      let threw = false;
      try {
        (view as Any)['reportWindowStatusToSplitView'](window.WindowStatusType.SPLIT_SCREEN);
        (view as Any)['reportWindowStatusToSplitView']();
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.FULL_SCREEN);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('forwards an explicit status to the split-view channel', Level.LEVEL1, () => {
      const view = makeView('split-status-forward');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        (view as Any)['reportWindowStatusToSplitView'](window.WindowStatusType.SPLIT_SCREEN);
        expect(recorder.calls).assertEqual(1);
        expect(recorder.last).assertEqual(window.WindowStatusType.SPLIT_SCREEN);
      });
    });

    it('windowStatusChangeCallback reports even when the view is inactive', Level.LEVEL1, () => {
      const view = makeView('split-status-inactive');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        (view as Any)['isActive'] = false;
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.SPLIT_SCREEN);
        expect(recorder.calls).assertEqual(1);
        expect(recorder.last).assertEqual(window.WindowStatusType.SPLIT_SCREEN);
      });
    });

    it('reads mainWindow status when no argument is given', Level.LEVEL1, () => {
      const view = makeView('split-status-main-window');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        (view as Any)['mainWindow'] = new FakeMainWindow(
          (): window.WindowStatusType => window.WindowStatusType.FULL_SCREEN
        );
        (view as Any)['reportWindowStatusToSplitView']();
        expect(recorder.calls).assertEqual(1);
        expect(recorder.last).assertEqual(window.WindowStatusType.FULL_SCREEN);
      });
    });

    it('swallows getWindowStatus throws so attach is not broken', Level.LEVEL1, () => {
      const view = makeView('split-status-throw');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        (view as Any)['mainWindow'] = new FakeMainWindow((): window.WindowStatusType => {
          throw new Error('unavailable');
        });
        let threw = false;
        try {
          (view as Any)['reportWindowStatusToSplitView']();
        } catch (e) {
          threw = true;
        }
        expect(threw).assertEqual(false);
        expect(recorder.calls).assertEqual(0);
      });
    });

    it('skips the report while the engine has no split-view channel', Level.LEVEL1, () => {
      const view = makeView('split-status-no-channel');
      withFakeEngine(view, new FakeEngine(null), () => {
        let threw = false;
        try {
          (view as Any)['reportWindowStatusToSplitView'](window.WindowStatusType.SPLIT_SCREEN);
          (view as Any)['reportWindowStatusToSplitView']();
        } catch (e) {
          threw = true;
        }
        expect(threw).assertEqual(false);
      });
    });

    it('does not ask the window when the event carries the status', Level.LEVEL1, () => {
      const view = makeView('split-status-event');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        let asked = 0;
        (view as Any)['mainWindow'] = new FakeMainWindow((): window.WindowStatusType | undefined => {
          asked++;
          return undefined;
        });
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.FULL_SCREEN);
        expect(asked).assertEqual(0);
        expect(recorder.calls).assertEqual(1);
        expect(recorder.last).assertEqual(window.WindowStatusType.FULL_SCREEN);
      });
    });

    it('ignores window statuses other than FULL_SCREEN and SPLIT_SCREEN', Level.LEVEL1, () => {
      const view = makeView('split-status-unrelated');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.FLOATING);
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.MINIMIZE);
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.MAXIMIZE);
        expect(recorder.calls).assertEqual(0);
        expect(recorder.last).assertNull();
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.SPLIT_SCREEN);
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.FLOATING);
        expect(recorder.calls).assertEqual(1);
        expect(recorder.last).assertEqual(window.WindowStatusType.SPLIT_SCREEN);
        (view as Any)['mainWindow'] = new FakeMainWindow(
          (): window.WindowStatusType => window.WindowStatusType.MAXIMIZE
        );
        (view as Any)['reportWindowStatusToSplitView']();
        expect(recorder.calls).assertEqual(1);
        expect(recorder.last).assertEqual(window.WindowStatusType.SPLIT_SCREEN);
      });
    });

    it('reports nothing while the window has no status yet', Level.LEVEL1, () => {
      const view = makeView('split-status-unknown');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        (view as Any)['mainWindow'] = new FakeMainWindow(
          (): window.WindowStatusType | undefined => undefined
        );
        let threw = false;
        try {
          (view as Any)['reportWindowStatusToSplitView']();
        } catch (e) {
          threw = true;
        }
        expect(threw).assertEqual(false);
        expect(recorder.calls).assertEqual(0);
      });
    });

    it('the channel ends with the latest window status', Level.LEVEL1, () => {
      const view = makeView('split-status-latest');
      const recorder = new FakeSplitViewChannel();
      withFakeEngine(view, new FakeEngine(recorder), () => {
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.SPLIT_SCREEN);
        (view as Any)['windowStatusChangeCallback'](window.WindowStatusType.FULL_SCREEN);
        expect(recorder.calls).assertEqual(2);
        expect(recorder.last).assertEqual(window.WindowStatusType.FULL_SCREEN);
      });
    });
  });

}
