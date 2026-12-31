import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';

// 仅加载选择器返回的一张图片。按像素重新编码，不保留原图路径或元数据。
export async function pickReceipt(): Promise<string | null> {
  const options = new photoAccessHelper.PhotoSelectOptions();
  options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  options.maxSelectNumber = 1;
  const selected = await new photoAccessHelper.PhotoViewPicker().select(options);
  if (selected.photoUris.length === 0) return null;
  const file = await fileIo.open(selected.photoUris[0], fileIo.OpenMode.READ_ONLY);
  let source: image.ImageSource | undefined;
  let packer: image.ImagePacker | undefined;
  try {
    source = image.createImageSource(file.fd);
    const size = (await source.getImageInfo()).size;
    packer = image.createImagePacker();
    for (const limit of [1800, 1440, 1080, 800, 600]) {
      const scale = Math.min(1, limit / Math.max(size.width, size.height));
      const pixels = await source.createPixelMap({
        desiredSize: { width: Math.max(1, Math.round(size.width * scale)),
          height: Math.max(1, Math.round(size.height * scale)) }
      });
      try {
        const data = await packer.packToData(pixels, { format: 'image/jpeg', quality: 85 });
        if (data.byteLength <= 240 * 1024) {
          return new util.Base64Helper().encodeToStringSync(new Uint8Array(data));
        }
      } finally {
        await pixels.release();
      }
    }
    throw new Error('图片过大');
  } finally {
    if (packer) await packer.release().catch(() => {});
    if (source) await source.release().catch(() => {});
    await fileIo.close(file);
  }
}
