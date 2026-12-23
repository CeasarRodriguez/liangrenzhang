import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { floatingBall, screenshot, promptAction } from '@kit.ArkUI';
import { textRecognition } from '@kit.CoreVisionKit';
import { preferences } from '@kit.ArkData';
import { deviceInfo } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { MethodCall, MethodChannel } from '@ohos/flutter_ohos';
import { parsePaymentPage, BallPurchase } from './PaymentText';

interface BallRecord extends BallPurchase {
  scope: string;
  token: string;
  source: string;
}

export class PaymentBall {
  private controller?: floatingBall.FloatingBallController;
  private scope: string = '';
  private busy: boolean = false;
  private generation: number = 0;
  private context: common.UIAbilityContext;
  private channel: MethodChannel;

  constructor(context: common.UIAbilityContext, channel: MethodChannel) {
    this.context = context;
    this.channel = channel;
  }

  private supported(): boolean {
    return deviceInfo.sdkApiVersion >= 21 && canIUse('SystemCapability.Window.SessionManager') &&
      canIUse('SystemCapability.WindowManager.WindowManager.Core') && floatingBall.isFloatingBallEnabled();
  }

  private inbox(): preferences.Preferences {
    return preferences.getPreferencesSync(this.context, { name: 'payment_inbox' });
  }

  async handle(call: MethodCall): Promise<Object> {
    const scope = call.argument('scope') as string;
    if (call.method === 'captureStatus') {
      const status = new Map<string, Object>();
      status.set('supported', this.supported());
      status.set('sources', this.controller && scope === this.scope ? ['ball'] : new Array<string>());
      return status;
    }
    if (call.method === 'configureCapture') {
      const sources = call.argument('sources') as string[];
      if (sources.length === 0) return this.stop(false);
      return this.start(scope);
    }
    if (call.method === 'stopCapture') return this.stop(call.argument('clear') as boolean);
    const store = this.inbox();
    if (call.method === 'ackCaptures') {
      const tokens = call.argument('tokens') as string[];
      tokens.forEach((token: string) => store.deleteSync(token));
      await store.flush();
      return true;
    }
    const rows: BallRecord[] = [];
    const entries = store.getAllSync();
    for (const token of Object.keys(entries)) {
      const row = JSON.parse(store.getSync(token, '') as string) as BallRecord;
      if (row.time < Date.now() - 30 * 86400000) store.deleteSync(token);
      else if (row.scope === scope) rows.push(row);
    }
    await store.flush();
    return rows;
  }

  private async start(scope: string): Promise<boolean> {
    if (!scope || !this.supported()) return false;
    const generation = ++this.generation;
    const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(this.context,
      ['ohos.permission.CUSTOM_SCREEN_CAPTURE']);
    if (permission.authResults[0] !== 0 || generation !== this.generation) return false;
    const ball = await floatingBall.create({ context: this.context });
    if (generation !== this.generation) return false;
    ball.on('stateChange', (state: floatingBall.FloatingBallState) => {
      if (state === floatingBall.FloatingBallState.STOPPED && this.controller === ball) {
        this.controller = undefined;
        this.scope = '';
      }
    });
    ball.on('click', () => { this.recognize(ball); });
    await ball.startFloatingBall({ template: floatingBall.FloatingBallTemplate.NORMAL, title: '两人账', content: '记一笔' });
    if (generation !== this.generation) {
      await ball.stopFloatingBall();
      return false;
    }
    this.scope = scope;
    this.controller = ball;
    return true;
  }

  private async stop(clear: boolean): Promise<boolean> {
    this.generation++;
    const current = this.controller;
    this.scope = '';
    this.controller = undefined;
    if (current) {
      current.off('click');
      await current.stopFloatingBall().catch(() => {});
    }
    if (clear) {
      const store = this.inbox();
      store.clearSync();
      await store.flush();
    }
    return true;
  }

  private async recognize(ball: floatingBall.FloatingBallController): Promise<void> {
    if (this.busy || this.controller !== ball || !this.scope) return;
    this.busy = true;
    const generation = this.generation;
    const scope = this.scope;
    let pixels: image.PixelMap | undefined;
    try {
      const info = await ball.getFloatingBallWindowInfo();
      if (generation !== this.generation) return;
      pixels = await screenshot.capture({ blackWindowIds: [info.windowId] });
      if (generation !== this.generation) return;
      await ball.restoreMainWindow({ bundleName: this.context.abilityInfo.bundleName, abilityName: 'EntryAbility' });
      if (pixels.getImageInfoSync().pixelFormat !== image.PixelMapFormat.RGBA_8888) {
        await pixels.convertPixelFormat(image.PixelMapFormat.RGBA_8888);
      }
      const result = await textRecognition.recognizeText({ pixelMap: pixels }, { isDirectionDetectionSupported: false });
      await pixels.release();
      pixels = undefined;
      if (generation !== this.generation) return;
      const purchase = parsePaymentPage(result.value, Date.now());
      if (!purchase) {
        promptAction.showToast({ message: '未识别到明确的消费金额，请手动记账' });
        return;
      }
      const token = util.generateRandomUUID(true);
      const row: BallRecord = { scope: scope, source: 'ball', token: token, amount: purchase.amount,
        time: purchase.time, merchant: purchase.merchant, channel: purchase.channel };
      const store = this.inbox();
      store.putSync(token, JSON.stringify(row));
      await store.flush();
      if (generation === this.generation) this.channel.invokeMethod('captureChanged', null);
    } catch {
      promptAction.showToast({ message: '无法识别此页面，请检查截屏授权或手动记账' });
    } finally {
      this.busy = false;
      if (pixels) await pixels.release().catch(() => {});
    }
  }
}
