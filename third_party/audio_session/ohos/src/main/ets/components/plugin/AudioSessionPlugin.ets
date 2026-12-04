/**
 * Copyright (c) 2024 Hunan OpenValley Digital Industry Development Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
 
import { FlutterPlugin, FlutterPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/FlutterPlugin';
import AbilityAware from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityAware';
import { AbilityPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityPluginBinding';
import MethodChannel, { MethodCallHandler, MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';
import OhosAudioManager from './OhosAudioManager';
import { Log } from '@ohos/flutter_ohos';

/** AudioSessionPlugin **/
export default class AudioSessionPlugin implements FlutterPlugin, MethodCallHandler, AbilityAware {
  private channel: MethodChannel | null = null;
  private ohosAudioManager: OhosAudioManager | null = null;
  private static readonly MAX_INSTANCES: number = 8;
  private static instances: AudioSessionPlugin[] = [];
  private static configuration: Map<ESObject, ESObject> | null = null;

  constructor() {
  }

  getUniqueClassName(): string {
    return 'AudioSessionPlugin'
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'com.ryanheise.audio_session');
    this.channel.setMethodCallHandler(this);
    this.ohosAudioManager = new OhosAudioManager(binding.getApplicationContext(), binding.getBinaryMessenger());
    // 限制静态实例表长度，避免异常重复 attach 导致无限累积
    if (AudioSessionPlugin.instances.length >= AudioSessionPlugin.MAX_INSTANCES) {
      Log.w('AudioSessionPlugin', 'instances exceeded MAX_INSTANCES, dropping oldest');
      AudioSessionPlugin.instances.shift();
    }
    AudioSessionPlugin.instances.push(this);
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    // Ability 重建后恢复系统级监听（onDetachedFromAbility 会释放）
    this.ohosAudioManager?.ensureSystemListeners();
  }

  onDetachedFromAbility(): void {
    // Ability 分离时（如配置变更导致 Ability 重建）兜底释放系统级监听（deviceChange /
    // audioSessionDeactivated），避免循环引用导致 Singleton 无法 GC。
    // 注意：此处仅清理系统级监听，保留 MethodChannel/实例注册（engine 仍存活），全量释放交由 onDetachedFromEngine。
    this.ohosAudioManager?.releaseSystemListeners();
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    // 先释放系统监听/资源，再取消 channel handler，避免 dispose 期间回调落到已清空的 channel
    this.ohosAudioManager?.dispose();
    this.ohosAudioManager = null;
    if (this.channel != null) {
      this.channel.setMethodCallHandler(null);
    }
    this.channel = null;
    let index: number = AudioSessionPlugin.instances.indexOf(this);
    if (index !== -1) {
      AudioSessionPlugin.instances.splice(index, 1);
    }
    // 当无存活的 Plugin 实例时，清理跨实例共享的静态配置，避免数据残留
    AudioSessionPlugin.clearConfigurationIfIdle();
  }

  private static clearConfigurationIfIdle(): void {
    if (AudioSessionPlugin.instances.length == 0 && AudioSessionPlugin.configuration != null) {
      AudioSessionPlugin.configuration.clear();
      AudioSessionPlugin.configuration = null;
    }
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    try {
      Log.i('AudioSessionPlugin', 'onMethodCall: ' + call.method);
      switch (call.method) {
        case 'setConfiguration': {
          const args: ESObject[] = call.args as ESObject[];
          if (args == null || args.length < 1 || args[0] == null) {
            result.error('InvalidArgs', 'setConfiguration requires at least 1 argument', null);
            break;
          }
          Log.i('AudioSessionPlugin', 'setConfiguration: ' + args[0]);
          const configuration: Map<ESObject, ESObject> = args[0] as Map<ESObject, ESObject>;
          AudioSessionPlugin.configuration = configuration;
          result.success(null);
          this.invokeMethod('onConfigurationChanged', configuration);
          break;
        }
        case 'getConfiguration': {
          result.success(AudioSessionPlugin.configuration);
          break;
        }
        default:
          result.notImplemented();
          break;
      }
    } catch (err) {
      Log.e('AudioSessionPlugin', 'onMethodCall failed: ' + err);
      result.error('AudioSessionPluginError', 'Method call failed: ' + err, null);
    }
  }

  private invokeMethod(method: string, ...args: ESObject[]): void {
    for(let i = 0; i < AudioSessionPlugin.instances.length; i++) {
      const instance = AudioSessionPlugin.instances[i];
      const channel = instance.channel;
      if (channel != null) {
        const list: ESObject[] = [...args]
        channel.invokeMethod(method, list);
      }
    }
  }
}
