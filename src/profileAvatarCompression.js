// CM132: original avatar is processed locally; only a bounded re-encoded image is uploaded.
export const AVATAR_INPUT_MAX = 10 * 1024 * 1024;
export const AVATAR_UPLOAD_MAX = 500 * 1024;
export const AVATAR_MAX_EDGE = 1024;
export const AVATAR_TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/heic', 'image/heif'];
export const AVATAR_ACCEPT = AVATAR_TYPES.join(',')+',image/jpg,image/pjpeg,image/x-png,image/heic-sequence,image/heif-sequence,.jpg,.jpeg,.png,.webp,.avif,.heic,.heif';
const aliases = {'image/jpg':'image/jpeg','image/pjpeg':'image/jpeg','image/x-png':'image/png','image/heic-sequence':'image/heic','image/heif-sequence':'image/heif'};
const extensions = {jpg:'image/jpeg',jpeg:'image/jpeg',png:'image/png',webp:'image/webp',avif:'image/avif',heic:'image/heic',heif:'image/heif'};
function declaredType(file) {
  const type = String(file?.type || '').toLowerCase();
  if (type && type !== 'application/octet-stream') return aliases[type] || type;
  return extensions[String(file?.name || '').split('.').pop().toLowerCase()] || '';
}

export function validateAvatarInput(file) {
  if (!file || !Number.isFinite(file.size) || file.size <= 0)
    throw new Error('فایل عکس خالی است؛ عکس دیگری انتخاب کن.');
  if (file.size > AVATAR_INPUT_MAX)
    throw new Error('حجم عکس انتخابی نباید بیشتر از ۱۰ مگابایت باشد.');
  if (!AVATAR_TYPES.includes(declaredType(file)))
    throw new Error('فرمت عکس پشتیبانی نمی‌شود؛ تصویر JPG، PNG، WebP، AVIF یا HEIC/HEIF انتخاب کن.');
}

export function avatarDimensions(width, height, edge = AVATAR_MAX_EDGE) {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width < 1 || height < 1 || width * height > 64_000_000)
    throw new Error('ابعاد عکس قابل پردازش نیست؛ عکس کوچک‌تری انتخاب کن.');
  const scale = Math.min(1, edge / Math.max(width, height));
  return [Math.max(1, Math.round(width * scale)), Math.max(1, Math.round(height * scale))];
}

// Inspect bytes, not just Android/iOS picker MIME labels. Never decode SVG or arbitrary documents.
export function sniffAvatarType(bytes) {
  const b = new Uint8Array(bytes);
  const str = (offset, length) => String.fromCharCode(...b.slice(offset,offset+length));
  if (b.length>=3 && b[0]===255 && b[1]===216 && b[2]===255) return 'image/jpeg';
  if (b.length>=8 && [137,80,78,71,13,10,26,10].every((v,i)=>b[i]===v)) return 'image/png';
  if (b.length>=12 && str(0,4)==='RIFF' && str(8,4)==='WEBP') return 'image/webp';
  if (b.length>=16 && str(4,4)==='ftyp') {
    const brands = [str(8,4)];
    for(let i=16;i+4<=Math.min(b.length, new DataView(b.buffer,b.byteOffset,b.byteLength).getUint32(0));i+=4) brands.push(str(i,4));
    if (brands.some(x=>x==='avif'||x==='avis')) return 'image/avif';
    if (brands.some(x=>['heic','heix','hevc','hevx','heis','hevm','hevs'].includes(x))) return 'image/heic';
    if (brands.some(x=>x==='mif1'||x==='msf1')) return 'image/heif';
  }
  return '';
}

// Read bytes once; normalize the Blob MIME for mobile pickers. Use a local data URL as a
// fallback if a WebKit/embedded browser cannot decode an object URL. Nothing is uploaded here.
function loadImage(src) {
  const image = new Image();
  return new Promise((resolve,reject)=>{
    const finish=(fn)=>()=>{clearTimeout(timer);image.onload=null;image.onerror=null;fn();};
    const timer=setTimeout(()=>finish(reject)(),12000);
    image.onload=finish(()=>resolve(image));
    image.onerror=finish(reject);
    image.src=src;
  });
}
function localDataUrl(blob) {
  return new Promise((resolve,reject)=>{
    const reader=new FileReader();
    const done=(fn)=>()=>{clearTimeout(timer);reader.onload=null;reader.onerror=null;reader.onabort=null;fn();};
    const timer=setTimeout(()=>{done(reject)();reader.abort();},12000);
    reader.onload=done(()=>resolve(reader.result));
    reader.onerror=done(reject);
    reader.onabort=done(reject);
    reader.readAsDataURL(blob);
  });
}
async function decodeAvatar(file) {
  const bytes=await file.arrayBuffer();
  const detected=sniffAvatarType(bytes.slice(0,256));
  if(!detected)throw new Error('محتوای فایل یک تصویر معتبر نیست؛ عکس دیگری انتخاب کن.');
  const normalized=new Blob([bytes],{type:detected});
  const url=URL.createObjectURL(normalized);
  try {
    const image=await loadImage(url);
    return {image,dispose:()=>URL.revokeObjectURL(url)};
  } catch {
    URL.revokeObjectURL(url);
    try {
      const image=await loadImage(await localDataUrl(normalized));
      return {image,dispose:()=>{image.src='';}};
    }catch{
      throw new Error(detected==='image/heic'||detected==='image/heif'?'این مرورگر نمی‌تواند عکس HEIC/HEIF را بخواند؛ عکس را با فرمت JPG ذخیره و دوباره انتخاب کن.':'مرورگر نتوانست عکس را بخواند؛ یک عکس معتبر دیگر انتخاب کن.');
    }
  }
}

function encode(canvas, quality) {
  return new Promise((resolve,reject) => {
    const timer=setTimeout(()=>reject(new Error('فشرده‌سازی عکس بیش از حد طول کشید؛ عکس کوچک‌تری انتخاب کن.')),15000);
    try {canvas.toBlob(blob=>{clearTimeout(timer);resolve(blob);},'image/jpeg',quality);}
    catch(err){clearTimeout(timer);reject(err);}
  });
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

// Safe, user-facing errors. Never render response bodies, credentials, or object paths.
export function avatarHttpError(status) {
  if(status===401||status===403)return 'نشست ورود یا مجوز بارگذاری معتبر نیست؛ دوباره وارد حساب شو و تلاش کن.';
  if(status===413)return 'حجم تصویر ارسالی بیش از حد مجاز است؛ عکس کوچک‌تری انتخاب کن.';
  if(status===415||status===400||status===411)return 'سرور نتوانست تصویر ارسالی را بپذیرد؛ عکس JPG دیگری انتخاب کن.';
  if(status===429)return 'چند درخواست پشت سر هم ارسال شده؛ ۱۰ ثانیه صبر کن و دوباره تلاش کن.';
  if(status===507)return 'فضای ذخیرهٔ عکس در دسترس نیست؛ بعداً تلاش کن یا به مدیریت اطلاع بده.';
  return 'سرور ذخیرهٔ عکس موقتاً پاسخ موفق نداد؛ دوباره تلاش کن.';
}
