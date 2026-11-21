import './style.css';
import { initAnalytics, track } from './analytics.js';
import { createPhoto, deletePhoto, listPhotos, uploadFile } from './api.js';
import { initAuth, signIn, signOut } from './auth.js';

const MAX_BYTES = 8 * 1024 * 1024;
const POLL_INTERVAL_MS = 2000;
const POLL_ATTEMPTS = 20;

const element = (id) => document.getElementById(id);
const message = element('message');

function showMessage(text, isError = false) {
  message.textContent = text;
  message.classList.toggle('error', isError);
}

function photoCard(photo) {
  const card = document.createElement('article');
  card.className = 'card';

  const frame = document.createElement('a');
  frame.className = 'frame';
  frame.href = photo.originalUrl;
  frame.target = '_blank';
  frame.rel = 'noopener';
  if (photo.thumbUrl) {
    const image = document.createElement('img');
    image.src = photo.thumbUrl;
    image.alt = photo.title;
    image.loading = 'lazy';
    frame.appendChild(image);
  } else {
    frame.textContent = photo.status === 'failed' ? 'Could not process this file' : 'Processing…';
  }

  const title = document.createElement('h3');
  title.textContent = photo.title;

  const details = document.createElement('p');
  const size = photo.width ? ` · ${photo.width}×${photo.height}` : '';
  details.textContent = `${new Date(photo.createdAt).toLocaleString()}${size}`;

  const badge = document.createElement('span');
  badge.className = `badge ${photo.status}`;
  badge.textContent = photo.status;

  const remove = document.createElement('button');
  remove.type = 'button';
  remove.className = 'ghost';
  remove.textContent = 'Delete';
  remove.addEventListener('click', async () => {
    remove.disabled = true;
    try {
      await deletePhoto(photo.photoId);
      track('delete_photo');
      await refresh();
    } catch (error) {
      showMessage(error.message, true);
      remove.disabled = false;
    }
  });

  const footer = document.createElement('div');
  footer.className = 'card-footer';
  footer.append(badge, remove);

  card.append(frame, title, details, footer);
  return card;
}

/** Reloads the gallery; returns true while a photo is still being processed. */
async function refresh() {
  const photos = await listPhotos();
  const container = element('photos');
  container.replaceChildren(...photos.map(photoCard));
  if (photos.length === 0) container.textContent = 'No screenshots yet. Upload your first one.';
  return photos.some((photo) => photo.status === 'pending');
}

/** The thumbnail is produced asynchronously on AWS, so poll until it shows up. */
async function waitForProcessing() {
  for (let attempt = 0; attempt < POLL_ATTEMPTS; attempt += 1) {
    await new Promise((resolve) => setTimeout(resolve, POLL_INTERVAL_MS));
    if (!(await refresh())) return;
  }
}

async function onUpload(event) {
  event.preventDefault();
  const file = element('file').files[0];
  const title = element('title').value.trim();
  if (!file || !title) return;
  if (file.size > MAX_BYTES) {
    showMessage('The file is larger than 8 MB.', true);
    return;
  }

  const button = element('upload');
  button.disabled = true;
  try {
    showMessage('Uploading…');
    const ticket = await createPhoto(title, file.type);
    await uploadFile(ticket.uploadUrl, file);
    track('upload_photo', { content_type: file.type, size_kb: Math.round(file.size / 1024) });

    element('upload-form').reset();
    showMessage('Uploaded. Creating the thumbnail…');
    await refresh();
    await waitForProcessing();
    showMessage('');
  } catch (error) {
    showMessage(error.message, true);
  } finally {
    button.disabled = false;
  }
}

async function start() {
  initAnalytics(import.meta.env.VITE_GA_MEASUREMENT_ID);
  element('sign-in').addEventListener('click', signIn);
  element('sign-out').addEventListener('click', signOut);
  element('upload-form').addEventListener('submit', onUpload);

  const { account, justSignedIn } = await initAuth();
  if (!account) {
    element('welcome').hidden = false;
    return;
  }

  if (justSignedIn) track('login', { method: 'Microsoft Entra ID' });
  element('user-name').textContent = account.name ?? account.username;
  element('session').hidden = false;
  element('gallery').hidden = false;

  // The free App Service plan sleeps when idle; the first call can take a while.
  showMessage('Loading your gallery…');
  try {
    await refresh();
    showMessage('');
  } catch (error) {
    showMessage(error.message, true);
  }
}

start();
