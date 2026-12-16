/* digib00age — which reader the Library's Read button opens, and the link that
   opens the desktop reader (DESKTOP_READER_SPEC.md §2, §3). */

// The desktop reader exists for Windows and Linux only. Android also says
// "Linux", so it is ruled out first. Chrome on Android with "Desktop site" on sends a Linux desktop's user agent with no
// "Android" in it, so for a Linux user agent the device is asked too (`device`, all of it optional: coarsePointer is
// whether the main pointer is a finger, maxTouchPoints and platform are `navigator`'s). A Windows PC with a touch
// screen is still a PC.
function isDesktopSystem(userAgent, device = {}) {
  if (/Android|CrOS|iPhone|iPad|Macintosh/.test(userAgent)) return false;
  if (device.platform === 'Android') return false;
  if (/Windows/.test(userAgent)) return true;
  if (!/Linux/.test(userAgent)) return false;
  if (device.coarsePointer === true) return false;
  // A touch screen and no word on the main pointer: not assumed to be a PC.
  if (device.coarsePointer === undefined && (device.maxTouchPoints ?? 0) > 0) return false;
  return true;
}

function resolveReaderChoice(serverChoice, userAgent, device) {
  return serverChoice === 'desktop' && isDesktopSystem(userAgent, device) ? 'desktop' : 'web';
}

// Always names the server, so a link can't open a comic from another library.
// `theme` is the page's chosen theme (cv_theme). Only light and dark are sent:
// for Auto the app follows the computer, and an installed app from before themes
// still takes the link.
function buildDesktopLink(origin, issueId, theme) {
  const link = `digib00age://open?server=${encodeURIComponent(origin)}&issue=${issueId}`;
  return theme === 'light' || theme === 'dark' ? `${link}&theme=${theme}` : link;
}

// For the Node tests; a browser has no `module`.
if (typeof module !== 'undefined') {
  module.exports = { isDesktopSystem, resolveReaderChoice, buildDesktopLink };
}
