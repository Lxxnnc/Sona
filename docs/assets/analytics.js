// Keep query strings and fragments out of BitChord website analytics.
window.va = window.va || function () {
  (window.vaq = window.vaq || []).push(arguments);
};

window.va("beforeSend", function (event) {
  const url = new URL(event.url, window.location.origin);
  return { ...event, url: url.origin + url.pathname };
});
