/*
* Copyright (c) 2023 Hunan OpenValley Digital Industry Development Co., Ltd. All rights reserved.
* Use of this source code is governed by a BSD-style license that can be
* found in the LICENSE_KHZG file.
*
* Based on PlatformPlugin.java originally written by
* Copyright (C) 2013 The Flutter Authors.
*
*/
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import { BusinessError } from '@kit.BasicServicesKit';
import PlatformChannel, {
  AppSwitcherDescription,
  Brightness,
  ClipboardContentFormat,
  HapticFeedbackType,
  PlatformMessageHandler,
  SoundType,
  SystemChromeStyle,
  SystemUiMode,
  SystemUiOverlay
} from '../embedding/engine/systemchannels/PlatformChannel';
import FlutterManager from '../embedding/ohos/FlutterManager';
import pasteboard from '@ohos.pasteboard';
import Log from '../util/Log';
import vibrator from '@ohos.vibrator';
import deviceInfo from '@ohos.deviceInfo';
import window from '@ohos.window';
import common from '@ohos.app.ability.common';
import { MethodResult } from './common/MethodChannel';
import Any from './common/Any';
import router from '@ohos.router';
import { PasteboardUtils } from '../util/PasteboardUtils';
import { FlutterView } from '../view/FlutterView';

/**
 * Plugin for handling platform-specific functionality in Flutter applications.
 * This class manages system UI, clipboard, haptic feedback, and other platform services.
 */
export default class PlatformPlugin {
  private static TAG = "PlatformPlugin";
  /** The callback handler for platform messages. */
  callback = new PlatformPluginCallback();

  /**
   * Constructs a new PlatformPlugin instance.
   * @param platformChannel - The PlatformChannel for communication with Flutter.
   * @param context - The application context.
   * @param platformPluginDelegate - Optional delegate for platform-specific behavior.
   */
  constructor(platformChannel: PlatformChannel, context: common.Context,
    platformPluginDelegate?: PlatformPluginDelegate) {
    this.callback.platformChannel = platformChannel;
    this.callback.context = context;
    this.callback.applicationContext = context?.getApplicationContext();
    this.callback.platform = this;
    this.callback.platformPluginDelegate = platformPluginDelegate ?? null;
    this.callback.platformChannel?.setPlatformMessageHandler(this.callback);
  }

  /**
   * Initializes the window references for system UI management.
   */
  initWindow() {
    try {
      let context = this.callback.context!!
      window.getLastWindow(context, (err, data) => {
        if (err.code) {
          Log.e(PlatformPlugin.TAG, "Failed to obtain the top window. Cause: " + JSON.stringify(err));
          return;
        }
        this.callback.lastWindow = data;
      });
      const uiAbility = FlutterManager.getInstance().getUIAbility(context);
      const windowStage = FlutterManager.getInstance().getWindowStage(uiAbility);
      this.callback.mainWindow = windowStage.getMainWindowSync();
    } catch (err) {
      Log.e(PlatformPlugin.TAG, "Failed to obtain the top window. Cause: " + JSON.stringify(err));
    }
  }


  /**
   * Updates the system UI overlays (status bar and navigation bar) visibility.
   */
  updateSystemUiOverlays(): void {
    this.callback.mainWindow?.setWindowSystemBarEnable(this.callback.showBarOrNavigation);

    // Manage window decoration (skip for fullscreen/immersive mode [], let maximize handle it)
    if (this.callback.showBarOrNavigation.length > 0 &&
      FlutterManager.getInstance().isWindowDecorSafeAreaAvoidSupported(this.callback.context)) {
      const shouldHideWindowDecor = this.callback.shouldHideWindowDecor();
      this.callback.mainWindow?.setWindowDecorVisible(!shouldHideWindowDecor);

      // Adjust padding based on window decoration visibility
      if (shouldHideWindowDecor) {
        const titleButtonRect = this.callback.mainWindow?.getTitleButtonRect();
        const paddingHeight = (titleButtonRect && titleButtonRect.height > 0) ? titleButtonRect.height : 0;
        this.callback.flutterView?.setPaddingTop(vp2px(paddingHeight));
      } else {
        this.callback.flutterView?.setPaddingTop(undefined);
      }
    }

    if (this.callback.currentTheme != null) {
      this.callback.setSystemChromeSystemUIOverlayStyle(this.callback.currentTheme);
    }
  }

  /**
   * Sets the UIAbility context for platform operations.
   * @param context - The UIAbility context
   */
  setUIAbilityContext(context: common.UIAbilityContext): void {
    this.callback.uiAbilityContext = context;
  }

  /**
   * Sets up a listener for system configuration changes.
   */
  setSystemChromeChangeListener(): void {
    if (this.callback.callbackId == null && this.callback.applicationContext != null) {
      let that = this;
      this.callback.callbackId = this.callback.applicationContext?.on('environment', {
        onConfigurationUpdated(config) {
          Log.d(PlatformPlugin.TAG, "onConfigurationUpdated: " + that.callback.showBarOrNavigation);
          that.callback.platformChannel?.systemChromeChanged(that.callback.showBarOrNavigation.includes('status'));
        },
        onMemoryLevel(level) {
        }
      })
    }
  }

  /**
   * Binds a FlutterView to this plugin.
   * @param flutterView - The FlutterView instance
   */
  setFlutterView(flutterView: FlutterView): void {
    this.callback.flutterView = flutterView;
  }

  /**
   * Destroys the platform plugin and cleans up resources.
   */
  public destroy() {
    if (this.callback.callbackId != null && this.callback.applicationContext != null) {
      try {
        this.callback.applicationContext?.off('environment', this.callback.callbackId);
      } catch(e) {
        Log.e(PlatformPlugin.TAG, "Failed to remove callback 'environment'. Cause: " + JSON.stringify(e));
      }
      this.callback.callbackId = null;
    }
    this.callback.platformChannel?.setPlatformMessageHandler(null);
  }
}

/**
 * Delegate interface for platform-specific behavior.
 */
export interface PlatformPluginDelegate {
  /**
   * Called when the system navigator should be popped.
   * @returns True if the delegate handled the pop, false otherwise.
   */
  popSystemNavigator(): boolean;
}

/**
 * Callback implementation for handling platform messages from Flutter.
 */
export class PlatformPluginCallback implements PlatformMessageHandler {
  private static TAG = "PlatformPluginCallback";

  /** Vibrator APIs belong to this system capability. */
  private static readonly VIBRATOR_SYSCAP = 'SystemCapability.Sensors.MiscDevice';
  /**
   * Preset effects and VibratePreset.intensity are both available from this API on,
   * the level the OHOS embedding is built against. Below it every type runs the
   * timed vibration.
   */
  private static readonly PRESET_EFFECT_API = 12;
  /** haptic.notice.success / warning / fail start at API 18. */
  private static readonly NOTICE_EFFECT_API = 18;
  /** VibrateAttribute.deviceId starts at API 19. */
  private static readonly DEVICE_ID_API = 19;
  /** Original duration of HapticFeedbackType.STANDARD. */
  private static readonly STANDARD_DURATION = 75;

  /** The PlatformPlugin instance this callback is associated with. */
  platform: PlatformPlugin | null = null;
  /** The main window for system UI operations. */
  mainWindow: window.Window | null = null;
  /** The last window reference. */
  lastWindow: window.Window | null = null;
  /** The PlatformChannel for communication with Flutter. */
  platformChannel: PlatformChannel | null = null;
  /** The delegate for platform-specific behavior. */
  platformPluginDelegate: PlatformPluginDelegate | null = null;
  /** The application context. */
  context: common.Context | null = null;
  /** Array indicating which system bars should be shown ('status' and/or 'navigation'). */
  showBarOrNavigation: ('status' | 'navigation')[] = ['status', 'navigation'];
  /** The UIAbility context for platform operations. */
  uiAbilityContext: common.UIAbilityContext | null = null;
  /** The callback ID for system configuration changes. */
  callbackId: number | null = null;
  /** The application context. */
  applicationContext: common.ApplicationContext | null = null;
  /** The current system UI theme style. */
  currentTheme: SystemChromeStyle | null = null;
  /** The FlutterView instance for padding control. */
  flutterView: FlutterView | null = null;
  /** canIUse(SystemCapability.Sensors.MiscDevice), read once. */
  private vibratorEnabled: boolean | null = null;
  /** isSupportEffect result per effect id, including an in-flight query. */
  private readonly effectSupport: Map<string, Promise<boolean>> = new Map();

  /**
   * Plays a system sound.
   * @param soundType - The type of sound to play.
   */
  playSystemSound(soundType: SoundType) {
  }

  /**
   * Triggers haptic feedback vibration.
   * Impacts and selection clicks are touch feedback. Notices are notification
   * feedback, so they follow the notification vibration switch, as does the
   * timed vibration they fall back to.
   * @param feedbackType - The type of haptic feedback
   */
  async vibrateHapticFeedback(feedbackType: HapticFeedbackType) {
    const touch: vibrator.Usage = 'touch';
    const notification: vibrator.Usage = 'notification';
    switch (feedbackType) {
      case HapticFeedbackType.STANDARD:
        await this.vibrateTime(PlatformPluginCallback.STANDARD_DURATION, touch);
        break;
      case HapticFeedbackType.LIGHT_IMPACT:
        await this.vibratePreset('haptic.effect.soft',
          PlatformPluginCallback.PRESET_EFFECT_API, 25, touch, 50);
        break;
      case HapticFeedbackType.MEDIUM_IMPACT:
        await this.vibratePreset('haptic.effect.hard',
          PlatformPluginCallback.PRESET_EFFECT_API, 150, touch, 60);
        break;
      case HapticFeedbackType.HEAVY_IMPACT:
        await this.vibratePreset('haptic.effect.hard',
          PlatformPluginCallback.PRESET_EFFECT_API, 300, touch, 100);
        break;
      case HapticFeedbackType.SELECTION_CLICK:
        await this.vibratePreset('haptic.clock.timer', PlatformPluginCallback.PRESET_EFFECT_API,
          100, touch);
        break;
      case HapticFeedbackType.SUCCESS_NOTIFICATION:
        await this.vibratePreset('haptic.notice.success',
          PlatformPluginCallback.NOTICE_EFFECT_API, PlatformPluginCallback.STANDARD_DURATION, notification);
        break;
      case HapticFeedbackType.WARNING_NOTIFICATION:
        await this.vibratePreset('haptic.notice.warning',
          PlatformPluginCallback.NOTICE_EFFECT_API, PlatformPluginCallback.STANDARD_DURATION, notification);
        break;
      case HapticFeedbackType.ERROR_NOTIFICATION:
        await this.vibratePreset('haptic.notice.fail',
          PlatformPluginCallback.NOTICE_EFFECT_API, PlatformPluginCallback.STANDARD_DURATION, notification);
        break;
    }
  }

  /**
   * Plays one preset under the given usage.
   * Below PRESET_EFFECT_API every type runs the timed vibration, as it does when
   * the effect itself needs a newer API. From there on the order follows the
   * vibrator guide: system capability, then vibrator.isSupportEffect. The original
   * timed vibration also runs when the effect is unavailable or a call rejects.
   * Missing intensity support is not a fallback; the system uses its default.
   */
  private async vibratePreset(
    effectId: string,
    minApiVersion: number,
    fallbackDuration: number,
    usage: vibrator.Usage,
    intensity?: number,
  ): Promise<void> {
    if (!this.isVibratorEnabled()) {
      return;
    }
    // OpenHarmony base APIs (since N) use sdkApiVersion. apiAvailable is API 26+.
    const apiVersion = deviceInfo.sdkApiVersion;
    if (apiVersion < PlatformPluginCallback.PRESET_EFFECT_API || apiVersion < minApiVersion) {
      await this.vibrateTime(fallbackDuration, usage);
      return;
    }

    try {
      if (await this.queryEffectSupport(effectId)) {
        await this.startPresetVibration(effectId, usage, intensity);
        return;
      }
    } catch (error) {
      Log.w(
        PlatformPluginCallback.TAG,
        `Failed to use preset haptic effect ${effectId}: ${JSON.stringify(error)}`,
      );
    }

    await this.vibrateTime(fallbackDuration, usage);
  }

  private isVibratorEnabled(): boolean {
    if (this.vibratorEnabled === null) {
      this.vibratorEnabled = canIUse(PlatformPluginCallback.VIBRATOR_SYSCAP);
      if (!this.vibratorEnabled) {
        Log.w(PlatformPluginCallback.TAG, `Vibrator syscap unavailable: ${PlatformPluginCallback.VIBRATOR_SYSCAP}`);
      }
    }
    return this.vibratorEnabled;
  }

  private queryEffectSupport(effectId: string): Promise<boolean> {
    const cached = this.effectSupport.get(effectId);
    if (cached !== undefined) {
      return cached;
    }
    const pending = vibrator.isSupportEffect(effectId).catch((error: BusinessError) => {
      this.effectSupport.delete(effectId);
      throw error as Error;
    });
    this.effectSupport.set(effectId, pending);
    return pending;
  }

  /**
   * deviceId is optional and defaults to -1 (the local device). From API 19 it is passed
   * explicitly, because the vibrator NAPI layer logs an error-level line for every
   * optional property that is absent. Older systems do not know the property, so it is
   * left out there.
   */
  private static vibrateAttribute(usage: vibrator.Usage): vibrator.VibrateAttribute {
    if (deviceInfo.sdkApiVersion < PlatformPluginCallback.DEVICE_ID_API) {
      return { id: 0, usage: usage };
    }
    return { id: 0, usage: usage, deviceId: -1 };
  }

  private async startPresetVibration(effectId: string, usage: vibrator.Usage,
    intensity?: number): Promise<void> {
    if (intensity !== undefined) {
      await vibrator.startVibration(
        { type: 'preset', effectId: effectId, count: 1, intensity: intensity },
        PlatformPluginCallback.vibrateAttribute(usage),
      );
      return;
    }
    await vibrator.startVibration(
      { type: 'preset', effectId: effectId, count: 1 },
      PlatformPluginCallback.vibrateAttribute(usage),
    );
  }

  private async vibrateTime(duration: number, usage: vibrator.Usage): Promise<void> {
    // STANDARD reaches this method directly, so the capability check cannot live in
    // vibratePreset alone.
    if (!this.isVibratorEnabled()) {
      return;
    }
    await vibrator.startVibration(
      { type: 'time', duration: duration },
      PlatformPluginCallback.vibrateAttribute(usage),
    );
  }

  /**
   * Sets the preferred screen orientation.
   * @param ohosOrientation - The orientation value.
   * @param result - The method result callback.
   */
  setPreferredOrientations(ohosOrientation: number, result: MethodResult) {
    try {
      Log.d(PlatformPluginCallback.TAG, "ohosOrientation: " + ohosOrientation);
      this.mainWindow!.setPreferredOrientation(ohosOrientation, (err: BusinessError) => {
        const errCode: number = err.code;
        if (errCode) {
          Log.e(PlatformPluginCallback.TAG, "Failed to set window orientation:" + JSON.stringify(err));
          result.error("error", JSON.stringify(err), null);
          return;
        }
        result.success(null);
      });
    } catch (exception) {
      Log.e(PlatformPluginCallback.TAG, "Failed to set window orientation:" + JSON.stringify(exception));
      result.error("error", JSON.stringify(exception), null);
    }
  }

  /**
   * Sets the application switcher description (mission label).
   * @param description - The app switcher description.
   */
  setApplicationSwitcherDescription(description: AppSwitcherDescription) {
    Log.d(PlatformPluginCallback.TAG, "setApplicationSwitcherDescription: " + JSON.stringify(description));
    try {
      let label: string = description?.label;
      this.uiAbilityContext?.setMissionLabel(label).then(() => {
        Log.d(PlatformPluginCallback.TAG, "Succeeded in seting mission label");
      })
    } catch (err) {
      Log.d(PlatformPluginCallback.TAG, "Failed to set mission label: " + JSON.stringify(err));
    }
  }

  /**
   * Shows the specified system UI overlays.
   * @param overlays - Array of overlays to show.
   */
  showSystemOverlays(overlays: SystemUiOverlay[]) {
    this.setSystemChromeEnabledSystemUIOverlays(overlays);
  }

  /**
   * Sets the system UI mode.
   * @param mode - The system UI mode to set.
   */
  showSystemUiMode(mode: SystemUiMode) {
    this.setSystemChromeEnabledSystemUIMode(mode);
  }

  /**
   * Sets up a listener for system UI changes.
   */
  setSystemUiChangeListener() {
    this.platform?.setSystemChromeChangeListener();
  }

  /**
   * Restores the system UI overlays to their previous state.
   */
  restoreSystemUiOverlays() {
    this.platform?.updateSystemUiOverlays();
  }

  /**
   * Sets the system UI overlay style (colors, brightness, etc.).
   * @param systemUiOverlayStyle - The style to apply.
   */
  setSystemUiOverlayStyle(systemUiOverlayStyle: SystemChromeStyle) {
    Log.d(PlatformPluginCallback.TAG, "systemUiOverlayStyle:" + JSON.stringify(systemUiOverlayStyle));
    this.setSystemChromeSystemUIOverlayStyle(systemUiOverlayStyle);
  }

  /**
   * Pops the system navigator (goes back in navigation stack).
   */
  popSystemNavigator() {
    if (this.platformPluginDelegate != null && this.platformPluginDelegate?.popSystemNavigator()) {
      return;
    }
    router.back();
  }

  /**
   * Gets data from the system clipboard.
   * @param result - The method result callback.
   */
  getClipboardData(result: MethodResult): void {
    let atManager = abilityAccessCtrl.createAtManager();
    atManager.requestPermissionsFromUser(this.uiAbilityContext, ['ohos.permission.READ_PASTEBOARD']).then((data) => {
      // https://developer.huawei.com/consumer/cn/doc/harmonyos-references-V5/js-apis-permissionrequestresult-V5
      // Permission request result codes:
      // -1: Not authorized, permission is configured but requires user to modify in Settings
      //  0: Granted
      //  2: Not authorized, request is invalid, possible reasons:
      //   - Target permission not declared in configuration file
      //   - Invalid permission name
      //   - Special conditions for certain permissions not met
      enum AuthResultStatus {
        NOT_CONFIGURED = -1,
        GRANTED = 0,
        INVALID_REQ = 2
      }

      let message: string = 'Failed to request permissions from user.';
      let authResult: number = data.authResults[0];
      switch (authResult) {
        case AuthResultStatus.GRANTED: {
          let systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
          systemPasteboard.getData().then(async (pasteData: pasteboard.PasteData) => {
            let pasteText: string = '';
            const recordCount: number = pasteData.getRecordCount();
            for (let i = 0; i < recordCount; i++) {
              const record = pasteData.getRecord(i);
              let text: string = '';
              if (typeof record.getValidTypes === 'function') {
                // For api14 and above, click here. More formats are supported
                text = await PasteboardUtils.getTargetTypesData(record);
              } else if (record.mimeType === pasteboard.MIMETYPE_TEXT_HTML) {
                const htmlText: StyledString = await StyledString.fromHtml(record.htmlText);
                text = htmlText.getString();
              } else if (record.mimeType === pasteboard.MIMETYPE_TEXT_PLAIN) {
                text = record.plainText;
              }
              pasteText += text;
            }
            let response: Any = new Map().set("text", pasteText);
            result.success(response);
          }).catch((err: BusinessError) => {
            Log.e(PlatformPluginCallback.TAG, "Failed to get PasteData. Cause: " + JSON.stringify(err));
            result.error("error", JSON.stringify(err), null);
          });
          break;
        }
        case AuthResultStatus.NOT_CONFIGURED: {
          message += 'Cause: Not configured in Settings';
          Log.i(PlatformPluginCallback.TAG, message);
          result.success(null);
          break;
        }
        case AuthResultStatus.INVALID_REQ: {
          message += 'Cause: Invalid request';
          Log.i(PlatformPluginCallback.TAG, message);
          result.success(null);
          break;
        }
        default: {
          message += `Unknown error: authResult=${authResult}`;
          result.error("error", message, null);
          break;
        }
      }
    }).catch((err: BusinessError) => {
      Log.e(PlatformPluginCallback.TAG, "Failed to request permissions from user. Cause: " + JSON.stringify(err));
      result.error("error", JSON.stringify(err), null);
    })
  }

  /**
   * Sets data to the system clipboard.
   * @param text - The text to set
   * @param result - The method result callback
   */
  setClipboardData(text: string, result: MethodResult) {
    let pasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    let systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    try {
      systemPasteboard.setDataSync(pasteData);
      result.success(null);
    } catch (err) {
      Log.d(PlatformPluginCallback.TAG, "Failed to set PasteData. Cause: " + JSON.stringify(err));
      result.error("error", JSON.stringify(err), null);
    }
  }

  /**
   * Checks if the clipboard contains string data.
   * @returns True if clipboard has strings, false otherwise
   */
  clipboardHasStrings(): boolean {
    return false;
  }

  /**
   * Sets the system UI mode (fullscreen, immersive, etc.).
   * @param mode - The system UI mode to set
   */
  setSystemChromeEnabledSystemUIMode(mode: SystemUiMode): void {
    Log.d(PlatformPluginCallback.TAG, "mode: " + mode);
    let uiConfig: ('status' | 'navigation')[] = [];
    if (mode == SystemUiMode.LEAN_BACK) {
      // Full screen mode, status and navigation bars can be shown by tapping anywhere on the display
      if (FlutterManager.getInstance().isInFreeMultiWindowMode()) {
        FlutterManager.getInstance().setUseFullScreenForFreeWindow(true, null)
      } else {
        FlutterManager.getInstance().setUseFullScreen(true, null);
      }
    } else if (mode == SystemUiMode.IMMERSIVE) {
      // Full screen mode, status and navigation bars can be shown by swiping from display edges, gesture not received by app
      if (FlutterManager.getInstance().isInFreeMultiWindowMode()) {
        FlutterManager.getInstance().setUseFullScreenForFreeWindow(true, null)
      } else {
        FlutterManager.getInstance().setUseFullScreen(true, null);
      }
    } else if (mode == SystemUiMode.IMMERSIVE_STICKY) {
      // Full screen mode, status and navigation bars can be shown by swiping from display edges, gesture received by app
      if (FlutterManager.getInstance().isInFreeMultiWindowMode()) {
        FlutterManager.getInstance().setUseFullScreenForFreeWindow(true, null)
      } else {
        FlutterManager.getInstance().setUseFullScreen(true, null);
      }
    } else if (mode == SystemUiMode.EDGE_TO_EDGE) {
      uiConfig = ['status', 'navigation'];
    } else {
      return;
    }
    this.showBarOrNavigation = uiConfig;
    this.platform?.updateSystemUiOverlays();
    // Explicitly set paddingTop based on mode:
    // - immersive/leanBack/immersiveSticky: status bar hidden → paddingTop=0 (no avoidance needed)
    // - edgeToEdge: status bar visible → paddingTop=undefined (use systemAvoidArea for avoidance)
    if (mode == SystemUiMode.IMMERSIVE_STICKY || mode == SystemUiMode.IMMERSIVE || mode == SystemUiMode.LEAN_BACK) {
      this.flutterView?.setPaddingTop(0);
    } else if (mode == SystemUiMode.EDGE_TO_EDGE) {
      this.flutterView?.setPaddingTop(undefined);
    }
  }

  /**
   * Sets the system UI overlay style with colors and brightness.
   * @param systemChromeStyle - The style configuration
   */
  setSystemChromeSystemUIOverlayStyle(systemChromeStyle: SystemChromeStyle): void {
    let isStatusBarLightIconValue: boolean = false;
    let statusBarContentColorValue: string | undefined = undefined;
    let statusBarColorValue: string | undefined = undefined;
    let navigationBarColorValue: string | undefined = undefined;
    let isNavigationBarLightIconValue: boolean = false;

    const currentProps = this.mainWindow?.getWindowSystemBarProperties();

    if (systemChromeStyle.statusBarIconBrightness != null) {
      switch (systemChromeStyle.statusBarIconBrightness) {
        case Brightness.DARK:
          isStatusBarLightIconValue = false;
          statusBarContentColorValue = '#000000';
          break;
        case Brightness.LIGHT:
          isStatusBarLightIconValue = true;
          statusBarContentColorValue = '#FFFFFF';
          break;
      }
    } else {
      isStatusBarLightIconValue = currentProps?.isStatusBarLightIcon ?? false;
      statusBarContentColorValue = currentProps?.statusBarContentColor ??
        (isStatusBarLightIconValue ? '#FFFFFF' : '#000000');
    }

    if (systemChromeStyle.statusBarColor != null) {
      statusBarColorValue = "#" + systemChromeStyle.statusBarColor.toString(16).padStart(8, '0');
    } else {
      statusBarColorValue = currentProps?.statusBarColor
    }

    if (systemChromeStyle.systemStatusBarContrastEnforced != null) {

    }

    if (systemChromeStyle.systemNavigationBarIconBrightness != null) {
      switch (systemChromeStyle.systemNavigationBarIconBrightness) {
        case Brightness.DARK:
          isNavigationBarLightIconValue = true;
          break;
        case Brightness.LIGHT:
          isNavigationBarLightIconValue = false;
      }
    } else {
      isNavigationBarLightIconValue = currentProps?.isNavigationBarLightIcon ?? false
    }

    if (systemChromeStyle.systemNavigationBarColor != null) {
      navigationBarColorValue = "#" + systemChromeStyle.systemNavigationBarColor.toString(16).padStart(8, '0');
    } else {
      navigationBarColorValue = currentProps?.navigationBarColor
    }

    if (systemChromeStyle.systemNavigationBarContrastEnforced != null) {

    }
    this.currentTheme = systemChromeStyle;
    const systemBarProperties: window.SystemBarProperties = {
      statusBarColor: statusBarColorValue,
      isStatusBarLightIcon: isStatusBarLightIconValue,
      statusBarContentColor: statusBarContentColorValue,
      navigationBarColor: navigationBarColorValue,
      isNavigationBarLightIcon: isNavigationBarLightIconValue,
      navigationBarContentColor: currentProps?.navigationBarContentColor,
      enableStatusBarAnimation: currentProps?.enableStatusBarAnimation,
      enableNavigationBarAnimation: currentProps?.enableNavigationBarAnimation,
    }
    Log.d(PlatformPluginCallback.TAG, "systemBarProperties: " + JSON.stringify(systemBarProperties));
    this.mainWindow?.setWindowSystemBarProperties(systemBarProperties);
  }

  /**
   * Sets which system UI overlays should be enabled.
   * @param overlays - Array of overlays to enable
   */
  setSystemChromeEnabledSystemUIOverlays(overlays: SystemUiOverlay[]): void {
    let uiConfig: ('status' | 'navigation')[] = [];
    if (overlays.length == 0) {

    }
    for (let index = 0; index < overlays.length; ++index) {
      let overlayToShow = overlays[index];
      switch (overlayToShow) {
        case SystemUiOverlay.TOP_OVERLAYS:
          uiConfig.push('status'); //hide navigation
          break;
        case SystemUiOverlay.BOTTOM_OVERLAYS:
          uiConfig.push('navigation'); //hide bar
          break;
      }
    }
    this.showBarOrNavigation = uiConfig;
    this.platform?.updateSystemUiOverlays();

    // Only set padding explicitly when updateSystemUiOverlays skipped the padding
    // block (non-freeform-window or empty overlays), to avoid overwriting the
    // title-button padding that updateSystemUiOverlays already set in freeform
    // multi-window mode.
    const isWindowDecorSupported = FlutterManager.getInstance()
      .isWindowDecorSafeAreaAvoidSupported(this.context);
    if (!isWindowDecorSupported || this.showBarOrNavigation.length === 0) {
      if (uiConfig.includes('status')) {
        this.flutterView?.setPaddingTop(undefined);
      } else {
        this.flutterView?.setPaddingTop(0);
      }
    }
  }

  /**
   * Determines whether to hide window decoration based on system UI overlay settings.
   * @returns True to hide window decoration, false to show it
   */
  shouldHideWindowDecor(): boolean {
    const hasStatus = this.showBarOrNavigation.includes('status');
    const hasNavigation = this.showBarOrNavigation.includes('navigation');

    // Edge-to-edge: ['status', 'navigation'] → show
    // Bottom only: ['navigation'] → hide
    // Top only: ['status'] → show

    return !hasStatus && hasNavigation;
  }
}
