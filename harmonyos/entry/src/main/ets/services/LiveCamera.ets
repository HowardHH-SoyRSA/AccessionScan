import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { display } from '@kit.ArkUI';
import { camera } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { webview } from '@kit.ArkWeb';

const DENIED: string = 'Allow camera access in Settings to scan live, or choose a photo.';
const UNAVAILABLE: string = 'The back camera is unavailable. Close other camera apps or choose a photo.';
const BAD_FRAME: string = 'Camera preview interrupted. Restart the scanner or choose a photo.';
const FRAME_INTERVAL_MS: number = 83;
const CHUNK: number = 90000;

// Prefer a main rear camera and the nearest supported NV21 profile to 1280 x 720.
function backCamera(manager: camera.CameraManager): camera.CameraDevice {
  let rear: camera.CameraDevice | undefined = undefined;
  for (const dev of manager.getSupportedCameras()) {
    if (dev.cameraPosition !== camera.CameraPosition.CAMERA_POSITION_BACK) {
      continue;
    }
    if (dev.cameraType === camera.CameraType.CAMERA_TYPE_DEFAULT) {
      return dev;
    }
    if (!rear) {
      rear = dev;
    }
  }
  if (!rear) {
    throw new Error(UNAVAILABLE);
  }
  return rear;
}

function previewProfile(manager: camera.CameraManager, dev: camera.CameraDevice): camera.Profile {
  const profiles = manager.getSupportedOutputCapability(dev, camera.SceneMode.NORMAL_PHOTO).previewProfiles;
  let best: camera.Profile | undefined = undefined;
  let distance: number = Number.MAX_VALUE;
  for (const profile of profiles) {
    const w = profile.size.width;
    const h = profile.size.height;
    if (profile.format !== camera.CameraFormat.CAMERA_FORMAT_YUV_420_SP ||
      w < 320 || h < 240 || w % 2 !== 0 || h % 2 !== 0 || w * h > 1920 * 1080) {
      continue;
    }
    const score = Math.abs(Math.max(w, h) - 1280) + 2 * Math.abs(Math.min(w, h) - 720);
    if (score < distance) {
      distance = score;
      best = profile;
    }
  }
  if (!best) {
    throw new Error(UNAVAILABLE);
  }
  return best;
}

// The ImageReceiver exposes the complete preview through its JPEG component
// even though the surface carries NV21. Remove row padding from both planes.
function compactNV21(part: image.Component, w: number, h: number, crop?: image.Region): ArrayBuffer {
  const stride = part.rowStride > 0 ? part.rowStride : w;
  const rows = h * 3 / 2;
  const bytes = part.byteBuffer;
  if (stride < w || bytes.byteLength < (rows - 1) * stride + w) {
    throw new Error(BAD_FRAME);
  }
  if (stride === w && !crop) {
    return bytes;
  }
  const x = crop ? crop.x : 0;
  const y = crop ? crop.y : 0;
  const width = crop ? crop.size.width : w;
  const height = crop ? crop.size.height : h;
  const packed = new ArrayBuffer(height * width * 3 / 2);
  const dst = new Uint8Array(packed);
  const src = new Uint8Array(bytes);
  for (let row = 0; row < height * 3 / 2; ++row) {
    const sourceRow = row < height ? y + row : h + y / 2 + row - height;
    const offset = sourceRow * stride + x;
    dst.set(src.subarray(offset, offset + width), row * width);
  }
  return packed;
}

// Match CSS object-fit:cover against the actual ArkWeb bounds. The camera
// surface is centered and cropped by the parent Stack, in physical pixels.
export class PreviewSurface {
  private view?: XComponentController;
  private viewWidth: number = 0;
  private viewHeight: number = 0;
  private sourceW: number = 0;
  private sourceH: number = 0;
  private drawWidth: number = 0;
  private drawHeight: number = 0;
  private left: number = 0;
  private top: number = 0;
  private right: number = 0;
  private bottom: number = 0;

  resize(controller: XComponentController, width: number, height: number): void {
    this.view = controller;
    this.viewWidth = Math.round(width);
    this.viewHeight = Math.round(height);
    this.layout();
  }

  id(): string {
    if (!this.view || !(this.viewWidth > 0 && this.viewHeight > 0)) {
      return '';
    }
    try {
      const id = this.view.getXComponentSurfaceId();
      return id && id !== '0' ? id : '';
    } catch {
      return '';
    }
  }

  configure(width: number, height: number, angle: number): void {
    if (!this.view) {
      throw new Error(UNAVAILABLE);
    }
    const swap = angle === 90 || angle === 270;
    this.sourceW = swap ? height : width;
    this.sourceH = swap ? width : height;
    this.view.setXComponentSurfaceRotation({ lock: true });
    if (!this.layout()) {
      throw new Error(UNAVAILABLE);
    }
  }

  private layout(): boolean {
    if (!this.view || !(this.sourceW > 0 && this.sourceH > 0 && this.viewWidth > 0 && this.viewHeight > 0)) {
      return false;
    }
    const scale = Math.max(this.viewWidth / this.sourceW, this.viewHeight / this.sourceH);
    const width = Math.round(scale * this.sourceW);
    const height = Math.round(scale * this.sourceH);
    try {
      this.view.setXComponentSurfaceRect({ surfaceWidth: width, surfaceHeight: height });
      this.drawWidth = width;
      this.drawHeight = height;
      return true;
    } catch {
      return false;
    }
  }

  crop(x: number, y: number, width: number, height: number): void {
    this.left = Math.max(0, x);
    this.top = Math.max(0, y);
    this.right = Math.min(1, x + width);
    this.bottom = Math.min(1, y + height);
  }

  // Invert aspect fill and clockwise sensor rotation, then expand to even
  // corners for NV21's 2 x 2 chroma blocks. Invalid guides use the full frame.
  region(w: number, h: number, angle: number): image.Region | undefined {
    if (!(this.right > this.left && this.bottom > this.top && this.drawWidth > 0 && this.drawHeight > 0)) {
      return undefined;
    }
    const visibleW = this.viewWidth / this.drawWidth;
    const visibleH = this.viewHeight / this.drawHeight;
    const x0 = 0.5 + (this.left - 0.5) * visibleW;
    const y0 = 0.5 + (this.top - 0.5) * visibleH;
    const x1 = 0.5 + (this.right - 0.5) * visibleW;
    const y1 = 0.5 + (this.bottom - 0.5) * visibleH;
    let left = x0;
    let top = y0;
    let right = x1;
    let bottom = y1;
    if (angle === 90) {
      left = y0;
      top = 1 - x1;
      right = y1;
      bottom = 1 - x0;
    } else if (angle === 180) {
      left = 1 - x1;
      top = 1 - y1;
      right = 1 - x0;
      bottom = 1 - y0;
    } else if (angle === 270) {
      left = 1 - y1;
      top = x0;
      right = 1 - y0;
      bottom = x1;
    }
    const x = Math.max(0, 2 * Math.floor(left * w / 2));
    const y = Math.max(0, 2 * Math.floor(top * h / 2));
    const width = Math.min(w, 2 * Math.ceil(right * w / 2)) - x;
    const height = Math.min(h, 2 * Math.ceil(bottom * h / 2)) - y;
    if (!(width >= 8 && height >= 8)) {
      return undefined;
    }
    return { x: x, y: y, size: { width: width, height: height } };
  }
}

// One native instance per start. A stopped instance can never resume or hand
// a stale image to another scan. No photo or preview file is created.
export class LiveCamera {
  private controller: webview.WebviewController;
  private getContext: () => common.UIAbilityContext;
  private report: (message: string, retry: boolean) => void;
  private surface?: PreviewSurface;
  private preview?: camera.PreviewOutput;
  private exposed: boolean = false;
  private ready: boolean = false;
  private announced: boolean = false;
  private debug: boolean = false;
  private width: number = 0;
  private height: number = 0;
  private lastAngle: number = -1;
  private period: number = 0;
  private arrivals: number = 0;
  private delivered: number = 0;
  private processing?: Promise<void>;
  private input?: camera.CameraInput;
  private session?: camera.PhotoSession;
  private output?: camera.PreviewOutput;
  private receiver?: image.ImageReceiver;
  private setup?: Promise<void>;
  private pending?: Promise<void>;
  private stopped: boolean = false;
  private running: boolean = false;
  private requested: boolean = true;
  private reading: boolean = false;
  private queued: boolean = false;
  private sending: boolean = false;
  private nextAt: number = 0;
  private timer: number = -1;
  private rotation: number = 90;
  private failures: number = 0;
  private partial: boolean = false;

  constructor(controller: webview.WebviewController, getContext: () => common.UIAbilityContext,
    report: (message: string, retry: boolean) => void, surface?: PreviewSurface) {
    this.surface = surface;
    this.controller = controller;
    this.getContext = getContext;
    this.report = report;
  }

  start(after: Promise<void>): void {
    this.setup = this.open(after).catch(() => {
      this.fail(UNAVAILABLE);
    });
  }

  request(): void {
    if (!this.stopped && !this.requested) {
      this.requested = true;
      if (this.running) {
        this.armTimeout();
      }
    }
  }

  private armTimeout(): void {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.fail(this.requested ? BAD_FRAME : 'Live camera paused. Start scanning again when ready.');
    }, this.requested ? 7000 : 30000);
  }

  private fail(message: string): void {
    if (!this.stopped) {
      this.report(message, message === BAD_FRAME || message === UNAVAILABLE);
    }
  }

  private async open(after: Promise<void>): Promise<void> {
    await after;
    if (this.stopped) {
      return;
    }
    const context = this.getContext();
    this.debug = context.applicationInfo?.debug === true;
    const access = abilityAccessCtrl.createAtManager();
    const permission = await access.requestPermissionsFromUser(context, ['ohos.permission.CAMERA']);
    if (this.stopped) {
      return;
    }
    if (permission.authResults.length !== 1 || permission.authResults[0] !== 0) {
      this.fail(DENIED);
      return;
    }
    const manager = camera.getCameraManager(context);
    const device = backCamera(manager);
    const profile = previewProfile(manager, device);
    this.rotation = device.cameraOrientation;
    const input = manager.createCameraInput(device);
    this.input = input;
    input.on('error', device, () => this.fail(UNAVAILABLE));
    await input.open();
    if (this.stopped) {
      return;
    }
    const receiver = image.createImageReceiver(profile.size, image.ImageFormat.JPEG, 4);
    this.receiver = receiver;
    const surface = await receiver.getReceivingSurfaceId();
    if (this.stopped) {
      return;
    }
    this.width = profile.size.width;
    this.height = profile.size.height;
    if (this.surface) {
      this.surface.configure(this.width, this.height, this.rotation);
      const id = this.surface.id();
      if (!id) {
        throw new Error(UNAVAILABLE);
      }
      const direct = manager.createPreviewOutput(profile, id);
      this.preview = direct;
      direct.on('error', () => this.fail(BAD_FRAME));
      direct.on('frameStart', () => {
        this.exposed = true;
        this.announce();
      });
    }
    const output = manager.createPreviewOutput(profile, surface);
    this.output = output;
    output.on('error', () => this.fail(BAD_FRAME));
    const session = manager.createSession<camera.PhotoSession>(camera.SceneMode.NORMAL_PHOTO);
    this.session = session;
    session.on('error', () => this.fail(UNAVAILABLE));
    session.beginConfig();
    session.addInput(input);
    if (this.preview) {
      session.addOutput(this.preview);
    }
    session.addOutput(output);
    await session.commitConfig();
    if (this.stopped) {
      return;
    }
    try {
      const continuous = camera.FocusMode.FOCUS_MODE_CONTINUOUS_AUTO;
      if (session.isFocusModeSupported(continuous)) {
        session.setFocusMode(continuous);
      }
    } catch {
      // Keep the device's default focus if adjustment is unavailable.
    }
    this.updateRotation(output);
    this.period = Date.now();
    receiver.on('imageArrival', () => {
      this.countArrival();
      this.arrived(receiver, output);
    });
    await session.start();
    this.running = true;
    this.announce();
    if (!this.stopped) {
      this.armTimeout();
    }
  }

  private updateRotation(output: camera.PreviewOutput): number {
    let angle = this.rotation;
    try {
      const degrees = display.getDefaultDisplaySync().rotation * 90;
      const value = output.getPreviewRotation(degrees);
      if (value === 0 || value === 90 || value === 180 || value === 270) {
        angle = value;
      }
    } catch {
      // Physical camera orientation is the portrait fallback.
    }
    if (this.surface && this.preview && angle !== this.lastAngle) {
      this.surface.configure(this.width, this.height, angle);
      this.preview.setPreviewRotation(angle, true);
      this.lastAngle = angle;
    }
    return angle;
  }

  private announce(): void {
    if (!this.running || this.stopped || this.announced || (this.preview && !this.exposed)) {
      return;
    }
    this.announced = true;
    const mode = this.preview ? 'native' : 'standard';
    if (this.debug) {
      hilog.info(0x0000, 'AccessionLive', 'preview=%{public}s', mode);
    }
    // Let JS select transparent or opaque mode before the first frame.
    this.controller.runJavaScript(
      'if(window.livePreviewMode){window.livePreviewMode("' + mode + '")};void 0'
    ).then(() => {
      this.ready = true;
    }).catch(() => this.fail(BAD_FRAME));
  }

  private countArrival(): void {
    if (!this.debug) {
      return;
    }
    this.arrivals++;
    const now = Date.now();
    const elapsed = now - this.period;
    if (elapsed >= 10000) {
      // CameraKit exposes first/last exposure on the display stream. This
      // counter measures the separate receiver, not the screen compositor.
      const rate = (this.arrivals * 1000 / elapsed).toFixed(1);
      const handed = (this.delivered * 1000 / elapsed).toFixed(1);
      hilog.info(0x0000, 'AccessionLive', 'receiver_fps=%{public}s sent_fps=%{public}s', rate, handed);
      this.period = now;
      this.arrivals = 0;
      this.delivered = 0;
    }
  }

  private arrived(receiver: image.ImageReceiver, output: camera.PreviewOutput): void {
    if (this.stopped) {
      return;
    }
    if (this.reading) {
      // If the surface fills during JPEG encoding, it cannot signal another
      // arrival. Drain its latest buffer as soon as the current read finishes.
      this.queued = true;
      return;
    }
    this.reading = true;
    this.pending = this.consume(receiver, output).catch(() => {
      if (!this.stopped && ++this.failures >= 3) {
        this.fail(BAD_FRAME);
      }
    }).finally(() => {
      this.reading = false;
      if (this.queued && !this.stopped) {
        this.queued = false;
        this.arrived(receiver, output);
      }
    });
  }

  private async consume(receiver: image.ImageReceiver, output: camera.PreviewOutput): Promise<void> {
    const frame = await receiver.readLatestImage();
    if (!frame) {
      return;
    }
    let pixels: image.PixelMap | undefined = undefined;
    let angle: number = 0;
    let cropped: boolean = false;
    try {
      // Continuously drain the surface queue but encode only a requested frame.
      if (!this.ready || this.processing || this.stopped || !this.requested || Date.now() < this.nextAt) {
        return;
      }
      this.nextAt = Date.now() + FRAME_INTERVAL_MS;
      const w = frame.size.width;
      const h = frame.size.height;
      const component = await frame.getComponent(image.ComponentType.JPEG);
      if (this.stopped) {
        return;
      }
      angle = this.updateRotation(output);
      const crop = this.surface?.region(w, h, angle);
      cropped = crop !== undefined;
      const bytes = compactNV21(component, w, h, crop);
      pixels = await image.createPixelMap(bytes, {
        size: crop ? crop.size : { width: w, height: h },
        srcPixelFormat: image.PixelMapFormat.NV21,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
    } finally {
      await frame.release().catch(() => {});
    }
    if (!pixels) {
      return;
    }
    // Keep draining the queued images while the requested frame is encoding
    // or crossing ArkWeb. Only one encoding job may exist at any time.
    this.processing = this.encode(pixels, angle, cropped).catch(() => {
      if (!this.stopped && ++this.failures >= 3) {
        this.fail(BAD_FRAME);
      }
    }).finally(() => {
      this.processing = undefined;
    });
  }

  private async encode(pixels: image.PixelMap, angle: number, cropped: boolean): Promise<void> {
    let data: string = '';
    try {
      if (this.stopped) {
        return;
      }
      if (angle !== 0) {
        await pixels.rotate(angle);
      }
      if (this.stopped) {
        return;
      }
      const packer = image.createImagePacker();
      try {
        const jpeg = await packer.packToData(pixels, { format: 'image/jpeg', quality: 82 });
        data = 'data:image/jpeg;base64,' + new util.Base64Helper().encodeToStringSync(new Uint8Array(jpeg));
      } finally {
        await packer.release();
      }
    } finally {
      await pixels.release();
    }
    if (this.stopped) {
      return;
    }
    // The page may call nextFrame synchronously inside liveFrame.
    this.requested = false;
    this.armTimeout();
    this.sending = true;
    try {
      await this.send(data, cropped);
      this.delivered++;
      this.failures = 0;
    } catch {
      this.fail(BAD_FRAME);
    } finally {
      this.sending = false;
    }
  }

  private async send(data: string, cropped: boolean): Promise<void> {
    const flag = cropped ? ',true' : '';
    if (data.length <= CHUNK) {
      await this.controller.runJavaScript('window.liveFrame(' + JSON.stringify(data) + flag + ');void 0');
      return;
    }
    this.partial = true;
    for (let offset = 0; offset < data.length && !this.stopped; offset += CHUNK) {
      const value = JSON.stringify(data.slice(offset, offset + CHUNK));
      const assign = offset === 0 ? 'window.__liveParts=' : 'window.__liveParts+=';
      await this.controller.runJavaScript(assign + value + ';void 0');
    }
    if (!this.stopped) {
      await this.controller.runJavaScript(
        '(()=>{const frame=window.__liveParts;delete window.__liveParts;window.liveFrame(frame' + flag + ')})();void 0'
      );
      this.partial = false;
    }
  }

  async stop(): Promise<void> {
    this.stopped = true;
    this.requested = false;
    clearTimeout(this.timer);
    await this.setup;
    const receiver = this.receiver;
    const session = this.session;
    const output = this.output;
    const input = this.input;
    try {
      receiver?.off('imageArrival');
    } catch {}
    if (session && this.running) {
      try {
        await session.stop();
      } catch {}
    }
    this.running = false;
    // A hidden Web page may suspend its response. All native buffers are
    // already released by the time JS transport starts, so never wait on it.
    await this.pending;
    if (!this.sending) {
      await this.processing;
    }
    try {
      await this.preview?.release();
    } catch {}
    try {
      await output?.release();
    } catch {}
    try {
      await input?.close();
    } catch {}
    try {
      await session?.release();
    } catch {}
    try {
      await receiver?.release();
    } catch {}
    if (this.partial) {
      try {
        this.controller.runJavaScript('delete window.__liveParts;void 0').catch(() => {});
      } catch {}
    }
  }
}

