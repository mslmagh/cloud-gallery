/** Loads Google Analytics 4. Without a measurement ID analytics stays off. */
export function initAnalytics(measurementId) {
  if (!measurementId) return;

  const script = document.createElement('script');
  script.async = true;
  script.src = `https://www.googletagmanager.com/gtag/js?id=${encodeURIComponent(measurementId)}`;
  document.head.appendChild(script);

  window.dataLayer = window.dataLayer || [];
  // gtag.js only understands the `arguments` object, not an array.
  window.gtag = function gtag() {
    window.dataLayer.push(arguments);
  };
  window.gtag('js', new Date());
  window.gtag('config', measurementId);
}

export function track(eventName, parameters = {}) {
  if (window.gtag) window.gtag('event', eventName, parameters);
}
