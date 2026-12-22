// CM132: original avatar is processed locally; only a bounded re-encoded image is uploaded.
export const AVATAR_INPUT_MAX = 10 * 1024 * 1024;
export const AVATAR_UPLOAD_MAX = 500 * 1024;
export const AVATAR_MAX_EDGE = 1024;
export const AVATAR_TYPES = ['image/jpeg', 'image/png', 'image/webp'];

export function validateAvatarInput(file) {
  if (!file || file.size <= 0 || !AVATAR_TYPES.includes(file.type))
    throw new Error('عکس معتبر با فرمت JPEG، PNG یا WebP انتخاب کن.');
  if (file.size > AVATAR_INPUT_MAX)
    throw new Error('حجم عکس انتخابی نباید بیشتر از ۱۰ مگابایت باشد.');
}

export function avatarDimensions(width, height, edge = AVATAR_MAX_EDGE) {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width < 1 || height < 1 || width * height > 64_000_000)
    throw new Error('ابعاد عکس قابل پردازش نیست؛ عکس کوچک‌تری انتخاب کن.');
  const scale = Math.min(1, edge / Math.max(width, height));
  return [Math.max(1, Math.round(width * scale)), Math.max(1, Math.round(height * scale))];
}

async function decodeAvatar(file) {
  // Image fallback works on browsers without createImageBitmap (including older iOS).
  const url = URL.createObjectURL(file);
  const image = new Image();
  try {
    await new Promise((resolve, reject) => {
      image.onload = resolve;
      image.onerror = reject;
      image.src = url;
    });
    return { image, dispose: () => URL.revokeObjectURL(url) };
  } catch {
    URL.revokeObjectURL(url);
    throw new Error('خواندن عکس ممکن نیست؛ یک عکس معتبر دیگر انتخاب کن.');
  }
}

function encode(canvas, quality) {
  return new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg', quality));
}

export async function compressAvatar(file) {
  validateAvatarInput(file);
  const {image, dispose} = await decodeAvatar(file);
  const canvas = document.createElement('canvas');
  try {
    const width = image.naturalWidth, height = image.naturalHeight;
    // Re-encode even small pictures; original bytes/metadata are never transmitted.
    for (const edge of [AVATAR_MAX_EDGE, 768, 512, 384, 256, 128]) {
      const [w, h] = avatarDimensions(width, height, edge);
      canvas.width = w;
      canvas.height = h;
      const ctx = canvas.getContext('2d');
      if (!ctx) throw new Error('مرورگر امکان آماده‌سازی عکس را ندارد.');
      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, w, h);
      ctx.drawImage(image, 0, 0, w, h);
      for (const quality of [0.9, 0.8, 0.65, 0.5]) {
        const blob = await encode(canvas, quality);
        if (blob && blob.type === 'image/jpeg' && blob.size > 0 && blob.size <= AVATAR_UPLOAD_MAX)
          return blob;
      }
    }
    throw new Error('فشرده‌سازی عکس انجام نشد؛ عکس دیگری انتخاب کن.');
  } finally {
    canvas.width = 0;
    canvas.height = 0;
    dispose();
  }
}
