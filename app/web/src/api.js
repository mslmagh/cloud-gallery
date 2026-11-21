import { getToken } from './auth.js';

const baseUrl = import.meta.env.VITE_API_BASE_URL.replace(/\/$/, '');

async function call(path, options = {}) {
  const headers = { Authorization: `Bearer ${await getToken()}` };
  if (options.body) headers['Content-Type'] = 'application/json';

  const response = await fetch(baseUrl + path, { ...options, headers });
  if (!response.ok) {
    const body = await response.json().catch(() => ({}));
    throw new Error(body.error ?? `Request failed (${response.status})`);
  }
  return response.status === 204 ? null : response.json();
}

export const listPhotos = () => call('/api/photos');

export const createPhoto = (title, contentType) =>
  call('/api/photos', { method: 'POST', body: JSON.stringify({ title, contentType }) });

export const deletePhoto = (photoId) => call(`/api/photos/${photoId}`, { method: 'DELETE' });

/** Sends the file straight to the private S3 bucket using the presigned URL from the API. */
export async function uploadFile(uploadUrl, file) {
  const response = await fetch(uploadUrl, {
    method: 'PUT',
    // Must match the content type the URL was signed for.
    headers: { 'Content-Type': file.type },
    body: file,
  });
  if (!response.ok) throw new Error(`Upload failed (${response.status})`);
}
