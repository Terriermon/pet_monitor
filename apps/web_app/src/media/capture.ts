export async function screenshot(video: HTMLVideoElement): Promise<Blob> {
  const canvas = document.createElement('canvas');
  canvas.width = video.videoWidth;
  canvas.height = video.videoHeight;
  const ctx = canvas.getContext('2d');
  if (!ctx || !canvas.width || !canvas.height) throw Error('尚无画面');
  ctx.drawImage(video, 0, 0);
  return new Promise((resolve, reject) =>
    canvas.toBlob(blob => blob ? resolve(blob) : reject(Error('截图失败')), 'image/png'));
}

export function record(stream: MediaStream, saved: (blob: Blob) => void, failed: () => void) {
  const recorder = new MediaRecorder(stream);
  const chunks: Blob[] = [];
  recorder.ondataavailable = ({ data }) => { if (data.size) chunks.push(data); };
  recorder.onerror = failed;
  recorder.onstop = () => {
    if (chunks.length) saved(new Blob(chunks, { type: recorder.mimeType }));
    else failed();
  };
  recorder.start(1000);
  return recorder;
}

export function download(blob: Blob, extension: string) {
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.download = 'Pet-Monitor-' + new Date().toISOString().replace(/[:.]/g, '-') + '.' + extension;
  link.href = url;
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
}
