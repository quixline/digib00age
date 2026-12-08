/* digib00age — which reader the Library's Read button opens, and the link that
   opens the desktop reader (DESKTOP_READER_SPEC.md §2, §3). */

// The desktop reader exists for Windows and Linux only. Android also says
// "Linux", so it is ruled out first.
function isDesktopSystem(userAgent) {
  if (/Android|CrOS|iPhone|iPad|Macintosh/.test(userAgent)) return false;
  return /Windows|Linux/.test(userAgent);
}

function resolveReaderChoice(serverChoice, userAgent) {
  return serverChoice === 'desktop' && isDesktopSystem(userAgent) ? 'desktop' : 'web';
}

// Always names the server, so a link can't open a comic from another library.
function buildDesktopLink(origin, issueId) {
  return `digib00age://open?server=${encodeURIComponent(origin)}&issue=${issueId}`;
}

// For the Node tests; a browser has no `module`.
if (typeof module !== 'undefined') {
  module.exports = { isDesktopSystem, resolveReaderChoice, buildDesktopLink };
}
