import { describe, it, expect, Level } from '@ohos/hypium';
import DartExecutor from '../../../../../main/ets/embedding/engine/dart/DartExecutor';
import FlutterNapi from '../../../../../main/ets/embedding/engine/FlutterNapi';
import FlutterEngine from '../../../../../main/ets/embedding/engine/FlutterEngine';
import KeyboardManager from '../../../../../main/ets/embedding/ohos/KeyboardManager';
import KeyEmbedderResponder from '../../../../../main/ets/embedding/ohos/KeyEmbedderResponder';
import { KeyEventHandler } from '../../../../../main/ets/embedding/ohos/KeyEventHandler';
import KeyData, { Type } from '../../../../../main/ets/embedding/ohos/KeyData';
import KeyEventChannel, { FlutterKeyEvent, EventResponseHandler } from '../../../../../main/ets/embedding/engine/systemchannels/KeyEventChannel';
import TextInputPlugin from '../../../../../main/ets/plugin/editing/TextInputPlugin';
import TextInputChannel from '../../../../../main/ets/embedding/engine/systemchannels/TextInputChannel';
import { BinaryMessenger, BinaryMessageHandler, BinaryReply, TaskQueue, TaskQueueOptions } from '../../../../../main/ets/plugin/common/BinaryMessenger';
import SendableBinaryMessageHandler from '../../../../../main/ets/plugin/common/SendableBinaryMessageHandler';
import Any from '../../../../../main/ets/plugin/common/Any';
import resourceManager from '@ohos.resourceManager';
import { common } from '@kit.AbilityKit';

function createKeyboardManager(): KeyboardManager {
  const context: common.Context = getContext();
  const rm: resourceManager.ResourceManager = context.resourceManager;
  const flutterNapi: FlutterNapi = new FlutterNapi();
  const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, rm);
  const engine: FlutterEngine = new FlutterEngine(context, null, flutterNapi, null);
  const textInputChannel: TextInputChannel = new TextInputChannel(dartExecutor);
  const textInputPlugin: TextInputPlugin = new TextInputPlugin(textInputChannel, '0');
  return new KeyboardManager(engine, textInputPlugin);
}

class FakeTaskQueue implements TaskQueue {}

class SentMessage {
  channel: string;
  message: ArrayBuffer | null;

  constructor(channel: string, message: ArrayBuffer | null) {
    this.channel = channel;
    this.message = message;
  }
}

class FakeMessenger implements BinaryMessenger {
  sendLog: Array<SentMessage> = [];
  sendCount: number = 0;

  makeBackgroundTaskQueue(options?: TaskQueueOptions): TaskQueue {
    return new FakeTaskQueue();
  }

  send(channel: String, message: ArrayBuffer | null, callback?: BinaryReply | null): void {
    this.sendLog.push(new SentMessage(channel as string, message));
    this.sendCount++;
  }

  setMessageHandler(channel: String, handler: BinaryMessageHandler | SendableBinaryMessageHandler | null,
    taskQueue?: TaskQueue, ...args: Object[]): void {}
}

class FakeKeyEvent {
  keyCode: number;
  type: number;
  timestamp: number;
  deviceId: number = 0;
  keyText: string = '';
  keySource: number = 0;
  intentionCode: number = 0;
  private modifierStates: Map<string, boolean> = new Map();

  constructor(keyCode: number, isDown: boolean, timestamp: number) {
    this.keyCode = keyCode;
    this.type = isDown ? 0 : 1;
    this.timestamp = timestamp;
  }

  setModifier(name: string, pressed: boolean): void {
    this.modifierStates.set(name, pressed);
  }

  getModifierKeyState(keys: string[]): boolean {
    for (const key of keys) {
      const state = this.modifierStates.get(key);
      if (state !== undefined) return state;
    }
    return false;
  }
}

class SpyKeyEventChannel extends KeyEventChannel {
  private spy: FakeMessenger;

  constructor(spy: FakeMessenger) {
    super(spy);
    this.spy = spy;
  }

  sendFlutterKeyEvent(keyEvent: FlutterKeyEvent, isKeyUp: boolean,
    responseHandler: EventResponseHandler): void {
    this.spy.send('flutter/keyevent', new ArrayBuffer(0));
  }
}

class KeyboardManagerFixture {
  manager: KeyboardManager;
  spy: FakeMessenger;

  constructor(manager: KeyboardManager, spy: FakeMessenger) {
    this.manager = manager;
    this.spy = spy;
  }
}

function createKeyboardManagerWithSpy(): KeyboardManagerFixture {
  const manager: Any = createKeyboardManager();
  const spy: FakeMessenger = new FakeMessenger();
  manager['keyEmbedderResponder'] = new KeyEmbedderResponder(spy);
  manager['keyEventChannel'] = new SpyKeyEventChannel(spy);
  manager['keyEventHandler'] = new KeyEventHandler(undefined);
  return new KeyboardManagerFixture(manager as KeyboardManager, spy);
}

export default function keyboardManagerTest() {
  describe('KeyboardManager.construct', () => {
    it('constructsWithoutCrash', Level.LEVEL1, () => {
      const manager: KeyboardManager = createKeyboardManager();
      expect(manager).not().assertNull();
    });
  });

  describe('KeyboardManager.getKeyboardState', () => {
    it('returnsEmptyMapInitially', Level.LEVEL1, () => {
      const manager: KeyboardManager = createKeyboardManager();
      const state: Map<number, number> = manager.getKeyboardState();
      expect(state).not().assertNull();
      expect(state.size).assertEqual(0);
    });
  });

  describe('KeyboardManager.onKeyEvent.emptyKeyDataFallback', () => {
    it('sendsEmptyKeyDataBeforeRawForAbruptUp', Level.LEVEL0, () => {
      const fixture: KeyboardManagerFixture = createKeyboardManagerWithSpy();
      // UP without a prior DOWN (the IME consumed the DOWN):
      // the empty KeyData must be sent before the raw message.
      const abruptUp: Any = new FakeKeyEvent(2049, false, 1000);
      fixture.manager.onKeyEvent(abruptUp);
      expect(fixture.spy.sendLog.length).assertEqual(2);
      expect(fixture.spy.sendLog[0].channel).assertEqual('flutter/keydata');
      expect(fixture.spy.sendLog[1].channel).assertEqual('flutter/keyevent');
      const sent = new KeyData(fixture.spy.sendLog[0].message as ArrayBuffer);
      expect(sent.physicalKey).assertEqual(0);
      expect(sent.logicalKey).assertEqual(0);
      expect(sent.isSynthesized).assertEqual(true);
      // The empty packet must not pollute the pressed-key state.
      expect(fixture.manager.getKeyboardState().size).assertEqual(0);
    });

    it('sendsEmptyKeyDataBeforeRawForKeyCodeZero', Level.LEVEL0, () => {
      const fixture: KeyboardManagerFixture = createKeyboardManagerWithSpy();
      const zeroCode: Any = new FakeKeyEvent(0, true, 1000);
      fixture.manager.onKeyEvent(zeroCode);
      expect(fixture.spy.sendLog.length).assertEqual(2);
      expect(fixture.spy.sendLog[0].channel).assertEqual('flutter/keydata');
      expect(fixture.spy.sendLog[1].channel).assertEqual('flutter/keyevent');
      const sent = new KeyData(fixture.spy.sendLog[0].message as ArrayBuffer);
      expect(sent.physicalKey).assertEqual(0);
      expect(sent.logicalKey).assertEqual(0);
      expect(fixture.manager.getKeyboardState().size).assertEqual(0);
    });

    it('sendsRealKeyDataBeforeRawForNormalDown', Level.LEVEL0, () => {
      const fixture: KeyboardManagerFixture = createKeyboardManagerWithSpy();
      const down: Any = new FakeKeyEvent(2049, true, 1000);
      fixture.manager.onKeyEvent(down);
      expect(fixture.spy.sendLog.length).assertEqual(2);
      expect(fixture.spy.sendLog[0].channel).assertEqual('flutter/keydata');
      const sent = new KeyData(fixture.spy.sendLog[0].message as ArrayBuffer);
      expect(sent.physicalKey == 0).assertFalse();
      expect(sent.type).assertEqual(Type.KDOWN);
      expect(fixture.spy.sendLog[1].channel).assertEqual('flutter/keyevent');
      expect(fixture.manager.getKeyboardState().size).assertEqual(1);
    });

    it('keepsDownUpPairsFreeOfEmptyFallback', Level.LEVEL0, () => {
      const fixture: KeyboardManagerFixture = createKeyboardManagerWithSpy();
      fixture.manager.onKeyEvent(new FakeKeyEvent(2049, true, 1000) as Any);
      fixture.manager.onKeyEvent(new FakeKeyEvent(2049, false, 2000) as Any);
      // down + up: 2 real KeyData + 2 raw, strictly interleaved, no fallback.
      expect(fixture.spy.sendLog.length).assertEqual(4);
      expect(fixture.spy.sendLog[0].channel).assertEqual('flutter/keydata');
      expect(fixture.spy.sendLog[1].channel).assertEqual('flutter/keyevent');
      expect(fixture.spy.sendLog[2].channel).assertEqual('flutter/keydata');
      expect(fixture.spy.sendLog[3].channel).assertEqual('flutter/keyevent');
      const last = new KeyData(fixture.spy.sendLog[2].message as ArrayBuffer);
      expect(last.type).assertEqual(Type.KUP);
      expect(fixture.manager.getKeyboardState().size).assertEqual(0);
    });
  });
}