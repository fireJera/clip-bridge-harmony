import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConstants } from '../common/constants/AppConstants';

const TAG: string = '[ImageStorage]';
const DOMAIN: number = 0x0000;

/**
 * Service for saving clipboard images to the app sandbox,
 * generating thumbnails, and cleaning up files on deletion.
 *
 * Images: {filesDir}/images/img_{id}_{ts}.jpg
 * Thumbnails: {filesDir}/thumbnails/thumb_{id}_{ts}.jpg
 */
export class ImageStorageService {
  private readonly imagesDir: string;
  private readonly thumbnailsDir: string;
  private dirsReady: boolean = false;

  constructor(filesDir: string) {
    this.imagesDir = `${filesDir}/images`;
    this.thumbnailsDir = `${filesDir}/thumbnails`;
  }

  private async ensureDirectories(): Promise<void> {
    if (this.dirsReady) return;
    try {
      if (!(await fs.access(this.imagesDir))) {
        await fs.mkdir(this.imagesDir);
      }
      if (!(await fs.access(this.thumbnailsDir))) {
        await fs.mkdir(this.thumbnailsDir);
      }
      this.dirsReady = true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'ensureDirectories failed: %{public}s', JSON.stringify(e));
    }
  }

  private async packJpeg(pixelMap: image.PixelMap, quality: number): Promise<ArrayBuffer> {
    const packer: image.ImagePacker = image.createImagePacker();
    const options: image.PackingOption = { format: 'image/jpeg', quality: quality };
    try {
      return await packer.packing(pixelMap, options);
    } finally {
      await packer.release();
    }
  }

  private async writeImage(path: string, data: ArrayBuffer): Promise<void> {
    const file: fs.File = await fs.open(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
    try {
      const bytesWritten: number = await fs.write(file.fd, data);
      if (bytesWritten !== data.byteLength) {
        throw new Error('Incomplete image write');
      }
    } finally {
      await fs.close(file);
    }
  }

  /**
   * Saves a PixelMap as a JPEG file and returns the absolute path.
   */
  async saveImage(pixelMap: image.PixelMap, tempId: number): Promise<string> {
    await this.ensureDirectories();
    const filePath: string = `${this.imagesDir}/img_${tempId}_${Date.now()}.jpg`;
    const data: ArrayBuffer = await this.packJpeg(pixelMap, 90);
    await this.writeImage(filePath, data);

    hilog.info(DOMAIN, TAG, 'Saved image: %{public}s (%d bytes)', filePath, data.byteLength);
    return filePath;
  }

  /**
   * Generates a scaled-down thumbnail from a PixelMap and returns the absolute path.
   * Uses ImageSource + DecodingOptions for proper API 12 scaling.
   */
  async generateThumbnail(pixelMap: image.PixelMap, tempId: number): Promise<string> {
    await this.ensureDirectories();
    const thumbPath = `${this.thumbnailsDir}/thumb_${tempId}_${Date.now()}.jpg`;

    // Get original dimensions
    const imageInfo = await pixelMap.getImageInfo();
    const origW = imageInfo.size.width;
    const origH = imageInfo.size.height;
    const maxSize = AppConstants.THUMBNAIL_SIZE;

    // Calculate target dimensions preserving aspect ratio
    let targetW: number;
    let targetH: number;
    if (origW >= origH) {
      targetW = maxSize;
      targetH = Math.round((origH / origW) * maxSize);
    } else {
      targetH = maxSize;
      targetW = Math.round((origW / origH) * maxSize);
    }
    if (targetH < 1) targetH = 1;
    if (targetW < 1) targetW = 1;

    // Pack original to buffer, then decode at target size
    const srcData: ArrayBuffer = await this.packJpeg(pixelMap, 80);
    const imageSource: image.ImageSource = image.createImageSource(srcData);
    const options: image.DecodingOptions = {
      desiredSize: { width: targetW, height: targetH },
      editable: false
    };
    let thumbData: ArrayBuffer;
    try {
      const thumbPixelMap: image.PixelMap = await imageSource.createPixelMap(options);
      try {
        thumbData = await this.packJpeg(thumbPixelMap, 75);
      } finally {
        await thumbPixelMap.release();
      }
    } finally {
      await imageSource.release();
    }
    await this.writeImage(thumbPath, thumbData);

    hilog.info(DOMAIN, TAG, 'Saved thumbnail: %{public}s (%dx%d)', thumbPath, targetW, targetH);
    return thumbPath;
  }

  /**
   * Deletes image and thumbnail files for a single entry.
   */
  async deleteImageFiles(imagePath: string, thumbnailPath: string): Promise<void> {
    try {
      if (imagePath && fs.accessSync(imagePath)) {
        fs.unlinkSync(imagePath);
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to delete image: %{public}s', JSON.stringify(e));
    }
    try {
      if (thumbnailPath && fs.accessSync(thumbnailPath)) {
        fs.unlinkSync(thumbnailPath);
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to delete thumbnail: %{public}s', JSON.stringify(e));
    }
  }

  /**
   * Deletes all image and thumbnail files (used on clear-all).
   */
  async deleteAllImageFiles(): Promise<void> {
    try {
      if (fs.accessSync(this.imagesDir)) {
        const files = fs.listFileSync(this.imagesDir);
        for (const f of files) {
          fs.unlinkSync(`${this.imagesDir}/${f}`);
        }
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to clean images dir: %{public}s', JSON.stringify(e));
    }
    try {
      if (fs.accessSync(this.thumbnailsDir)) {
        const files = fs.listFileSync(this.thumbnailsDir);
        for (const f of files) {
          fs.unlinkSync(`${this.thumbnailsDir}/${f}`);
        }
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to clean thumbnails dir: %{public}s', JSON.stringify(e));
    }
  }
}
