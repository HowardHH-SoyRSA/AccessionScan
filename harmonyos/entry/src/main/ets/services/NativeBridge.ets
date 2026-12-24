import { LiveCamera, PreviewSurface } from './LiveCamera';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { webview } from '@kit.ArkWeb';
import { camera, cameraPicker } from '@kit.CameraKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { BridgeMessage, readLabel } from './LabelReader';

async function fromCamera(context: common.UIAbilityContext): Promise<BridgeMessage> {
  // A writable, pre-created sandbox file prevents the camera from saving the lab photo to Gallery.
  const path = context.cacheDir + '/accessionscan-' + Date.now().toString() + '.jpg';
  const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE);
  try {
    await fileIo.close(file);
    const profile: cameraPicker.PickerProfile = {
      cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK,
      saveUri: fileUri.getUriFromPath(path)
    };
    const result = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.PHOTO], profile);
    if (result.resultCode !== 0 || !result.resultUri) {
      return { kind: 'cancel' };
    }
    return await readLabel(path);
  } finally {
    try {
      await fileIo.unlink(path);
    } catch {
      // A cancelled picker can already have removed its temporary destination.
    }
  }
}

async function fromAlbum(): Promise<BridgeMessage> {
  const options = new photoAccessHelper.PhotoSelectOptions();
  options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  options.maxSelectNumber = 1;
  const gallery = new photoAccessHelper.PhotoViewPicker();
  const selection = await gallery.select(options);
  if (!selection.photoUris || selection.photoUris.length === 0) {
    return { kind: 'cancel' };
  }
  return readLabel(selection.photoUris[0]);
}

async function saveList(context: common.UIAbilityContext, filename: string, csv: string): Promise<BridgeMessage> {
  if (typeof csv !== 'string' || csv.length === 0) {
    return { kind: 'error', message: 'No rows available for export.' };
  }
  const allowed = new RegExp('^[A-Za-z0-9 _.\u3400-\u9fff-]{1,76}\\.csv$', 'i');
  const name: string = typeof filename === 'string' && allowed.test(filename) && !filename.startsWith('.') ?
    filename : 'AccessionScan.csv';
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [name];
  const chooser = new picker.DocumentViewPicker(context);
  const uris = await chooser.save(options);
  if (uris.length === 0 || !uris[0]) {
    return { kind: 'cancel' };
  }
  // Only write to the destination chosen by the user. The web page never supplies a path.
  const data = new util.TextEncoder().encodeInto(csv);
  const file = await fileIo.open(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  try {
    let written = 0;
    while (written < data.byteLength) {
      const pending = data.slice(written).buffer;
      const n = await fileIo.write(file.fd, pending);
      if (n <= 0) {
        throw new Error('Incomplete export');
      }
      written += n;
    }
  } finally {
    await fileIo.close(file);
  }
  return { kind: 'exported' };
}

export class NativeBridge {
  private controller: webview.WebviewController;
  private getContext: () => common.UIAbilityContext;
  private attached: boolean = true;
  private busy: boolean = false;
  private visible: boolean = true;
  private stream?: LiveCamera;
  private surface: PreviewSurface = new PreviewSurface();
  private smooth: boolean = false;
  private closed: Promise<void> = Promise.resolve();

  constructor(controller: webview.WebviewController, getContext: () => common.UIAbilityContext) {
    this.controller = controller;
    this.getContext = getContext;
  }

  show(): void {
    this.visible = true;
  }

  hide(): void {
    this.visible = false;
    this.stopLive();
  }

  layout(controller: XComponentController, width: number, height: number): void {
    this.surface.resize(controller, width, height);
  }

  setLiveCrop(x: number, y: number, width: number, height: number): void {
    this.surface.crop(x, y, width, height);
  }

  startSmooth(): void {
    this.openCamera(this.surface.id() !== '');
  }

  startLive(): void {
    this.openCamera(false);
  }

  private openCamera(smooth: boolean): void {
    if (!this.attached || !this.visible || this.busy) {
      return;
    }
    if (this.stream && this.smooth === smooth) {
      this.stream.request();
      return;
    }
    this.stopLive();
    this.smooth = smooth;
    const stream = new LiveCamera(this.controller, this.getContext, (message: string, retry: boolean) => {
      this.stopLive();
      if (this.attached && this.visible) {
        if (smooth && retry) {
          // Rebuild from scratch after closing both outputs. Some devices
          // advertise the preview profile but reject duplicate outputs.
          this.openCamera(false);
          return;
        }
        this.controller.runJavaScript('window.liveError(' + JSON.stringify(message) + ');void 0').catch(() => {});
      }
    }, smooth ? this.surface : undefined);
    this.stream = stream;
    stream.start(this.closed);
  }

  nextFrame(): void {
    this.stream?.request();
  }

  stopLive(): void {
    const stream = this.stream;
    this.stream = undefined;
    if (stream) {
      this.closed = stream.stop().catch(() => {});
    }
  }

  detach(): void {
    this.attached = false;
    this.hide();
  }

  pick(source: string): void {
    if (source === 'camera') {
      this.perform(() => fromCamera(this.getContext()), 'Camera unavailable. Try a saved photo or enter the labels.');
    } else if (source === 'album') {
      this.perform(() => fromAlbum(), 'Unable to open the photo. Try a local JPEG or enter the labels.');
    } else {
      this.reply({ kind: 'error', message: 'Choose the camera or photo library.' });
    }
  }

  exportCsv(filename: string, csv: string): void {
    this.perform(() => saveList(this.getContext(), filename, csv), 'Export failed. Check free space and try a local folder.');
  }

  private async perform(operation: () => Promise<BridgeMessage>, errorText: string): Promise<void> {
    if (!this.attached || this.busy) {
      return;
    }
    this.busy = true;
    this.stopLive();
    await this.closed;
    if (!this.attached) {
      this.busy = false;
      return;
    }
    let result: BridgeMessage = { kind: 'cancel' };
    try {
      result = await operation();
    } catch {
      result = { kind: 'error', message: errorText };
    }
    try {
      await this.reply(result);
    } finally {
      this.busy = false;
    }
  }

  private async reply(result: BridgeMessage): Promise<void> {
    if (!this.attached) {
      return;
    }
    try {
      // Keep every ArkWeb message small even for textured camera images.
      const photo = result.image;
      if (photo && photo.length > 96000) {
        await this.controller.runJavaScript('window.__labelParts=[];void 0');
        for (let i = 0; i < photo.length && this.attached; i += 96000) {
          const part = JSON.stringify(photo.slice(i, i + 96000));
          await this.controller.runJavaScript('window.__labelParts.push(' + part + ');void 0');
        }
        if (this.attached) {
          await this.controller.runJavaScript(
            'window.nativeResult({kind:"read",text:"",image:window.__labelParts.join("")});window.__labelParts=[];void 0'
          );
        }
      } else {
        await this.controller.runJavaScript('window.nativeResult(' + JSON.stringify(result) + ');void 0');
      }
    } catch {
      if (this.attached && result.image) {
        await this.reply({ kind: 'error', message: 'Unable to open the photo. Try a smaller image.' });
      }
    }
  }
}
