import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';

export interface BridgeMessage {
  kind: string;
  text?: string;
  image?: string;
  message?: string;
}

async function correctOrientation(source: image.ImageSource, pixels: image.PixelMap): Promise<void> {
  let orientation: string = '';
  try {
    orientation = await source.getImageProperty(image.PropertyKey.ORIENTATION);
  } catch {
    // A missing EXIF orientation is valid.
    return;
  }
  if (orientation === 'Top-right' || orientation === 'Left-top' || orientation === 'Right-bottom') {
    await pixels.flip(true, false);
  }
  if (orientation === 'Bottom-left') {
    await pixels.flip(false, true);
  } else if (orientation === 'Bottom-right') {
    await pixels.rotate(180);
  } else if (orientation === 'Right-top' || orientation === 'Right-bottom') {
    await pixels.rotate(90);
  } else if (orientation === 'Left-bottom' || orientation === 'Left-top') {
    await pixels.rotate(270);
  }
}

// The embedded trained reader needs the image, including small handwritten strokes.
async function encodePhoto(pixels: image.PixelMap): Promise<string> {
  const packer = image.createImagePacker();
  try {
    const jpeg = await packer.packToData(pixels, { format: 'image/jpeg', quality: 90 });
    const encoder = new util.Base64Helper();
    return 'data:image/jpeg;base64,' + encoder.encodeToStringSync(new Uint8Array(jpeg));
  } finally {
    await packer.release();
  }
}

export async function readLabel(uri: string): Promise<BridgeMessage> {
  const input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const source = image.createImageSource(input.fd);
    try {
      const info = await source.getImageInfo(0);
      const ratio = Math.min(1, 1920 / Math.max(info.size.width, info.size.height));
      const decode: image.DecodingOptions = {
        editable: true,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: {
          width: Math.max(1, Math.round(info.size.width * ratio)),
          height: Math.max(1, Math.round(info.size.height * ratio))
        }
      };
      const pixels = await source.createPixelMap(decode);
      try {
        await correctOrientation(source, pixels);
        const photo = await encodePhoto(pixels);
        return { kind: 'read', text: '', image: photo };
      } finally {
        await pixels.release();
      }
    } finally {
      await source.release();
    }
  } finally {
    await fileIo.close(input);
  }
}
